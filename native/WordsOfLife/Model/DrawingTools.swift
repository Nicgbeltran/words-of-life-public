import Foundation

/// The drawing box's pens, set up the way GoodNotes has them: the pen, the brush, the pencil and the
/// highlighter each keep their own colour presets (three to start, up to twelve) and three thickness presets (the writing pens two finer ones besides); tapping
/// the chosen preset again changes it. The whole set is kept between drawings (`load`, `save`); the
/// paper and the page's size belong to the drawing being made.
struct DrawingTools: Codable, Equatable {
    /// `ball` is the pen (GoodNotes' ball pen, an even line); `pen` was its fountain pen, which
    /// follows pressure, and is no longer offered (the author, 2026-10-23: "Remove fountain pen
    /// entirely and just have ball pen as my only pen"): the case stays so what was saved with it
    /// decodes, a saved choice of it reads as the ball pen (`offered`), and strokes written with it
    /// stay as they were. `brush` is the brush pen, far more pressure-sensitive; `pencil` its Pencil
    /// tool, grainy graphite that shades with pressure and tilt (decision 79).
    /// The lasso picks strokes and text boxes up to move, resize, turn, recolour, copy or delete.
    /// `text` is GoodNotes' Text tool: tap the page for a text box and type.
    /// `shapes` and `tape` are GoodNotes' Shapes and Tape tools (DrawingShapes, DrawingTape).
    /// `laser` is its laser pointer: a dot or a fading trail that is never saved (PenGestures.swift).
    enum Mode: String, Codable, CaseIterable { case pen, ball, brush, pencil, marker, eraser, lasso, text, shapes, tape, laser }
    /// GoodNotes' stroke preset styles: each thickness preset of a pen draws solid, dashed or dotted.
    enum LineStyle: String, Codable, CaseIterable { case solid, dashed, dotted }

    /// How a pen takes the hand (GoodNotes' pen settings), kept per pen on this device: Pressure
    /// Sensitivity (the brush pen's, and the fountain pen's that's no longer offered; its middle, 0.5,
    /// is how the pens always were, and
    /// its least still follows pressure a little, as GoodNotes' "Min" does) and Stroke Stabilization
    /// (0, off, to 1: small shakes smoothed away as the line trails the pen). PenInk applies them.
    struct Feel: Codable, Equatable {
        var sensitivity = 0.5
        var stabilization = 0.0

        init(sensitivity: Double = 0.5, stabilization: Double = 0) {
            self.sensitivity = sensitivity
            self.stabilization = stabilization
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let s = (try? c.decode(Double.self, forKey: .sensitivity)) ?? 0.5
            let t = (try? c.decode(Double.self, forKey: .stabilization)) ?? 0
            sensitivity = s.isFinite ? min(1, max(0, s)) : 0.5
            stabilization = t.isFinite ? min(1, max(0, t)) : 0
        }
    }
    /// Precise erases only what the eraser touches; stroke takes whole strokes.
    enum EraserStyle: String, Codable, CaseIterable { case precise, stroke }
    /// GoodNotes' Erase Filter: what the eraser may take. Shapes go with the pens; tape only with
    /// everything or Tape only (GoodNotes' Erase Tape Only).
    enum EraseFilter: String, Codable, CaseIterable { case everything, pens, highlighter, tape }
    /// A loop drawn by hand, or a rectangle dragged corner to corner.
    enum LassoStyle: String, Codable, CaseIterable { case freehand, rectangle }

    /// One tool's colour and thickness presets, and which of each is chosen.
    struct Presets: Equatable {
        var colors: [String]
        var color: Int
        var sizes: [Double]
        var size: Int
        /// Each thickness preset's line style (the pens' and the brush's; others stay solid).
        var styles: [LineStyle] = [.solid, .solid, .solid]

        /// `finer` below his thicknesses, only what's finer than his finest; his own stay as they are, the
        /// one in hand and each one's line style with them. A set of three only: never widened twice.
        func widened(_ finer: [Double]) -> Presets {
            guard sizes.count == 3, let finest = sizes.min() else { return self }
            let added = finer.filter { $0 < finest }
            var p = self
            p.sizes = added + sizes
            p.size = size + added.count
            p.styles = Array(repeating: .solid, count: added.count) + (styles.count == 3 ? styles : [.solid, .solid, .solid])
            return p
        }

        var currentColor: String { colors[min(max(0, color), colors.count - 1)] }
        var currentSize: Double { sizes[min(max(0, size), sizes.count - 1)] }
        var currentStyle: LineStyle { styles.indices.contains(size) ? styles[size] : .solid }
    }

    static let maxColors = 12
    static let penRange = 1.0...24.0
    static let pencilRange = 1.0...16.0
    /// The tools whose thickness presets take a line style (the pens and the brush), and those
    /// with a Pressure Sensitivity, and a Stroke Stabilization (GoodNotes' pen and highlighter settings).
    static let styledModes: Set<Mode> = [.pen, .ball, .brush]
    static let sensitiveModes: Set<Mode> = [.pen, .brush]
    static let steadiedModes: Set<Mode> = [.pen, .ball, .brush, .marker]
    /// The tools that write (as against the eraser, the lasso and the Text tool).
    static let writingModes: Set<Mode> = [.pen, .ball, .brush, .pencil, .marker]
    /// PencilKit's even ink (`.monoline`) is at most 4 points wide: 4.8 × 0.825.
    static let ballRange = 1.0...4.8
    static let markerRange = 6.0...60.0
    static let eraserRange = 4.0...80.0
    static let defaultPen = Presets(colors: ["ink", "blue", "red"], color: 0, sizes: [2.5, 4, 7], size: 1)
    static let defaultBall = Presets(colors: ["ink", "blue", "red"], color: 0, sizes: [1.8, 2.8, 4.2], size: 1).widened(finerBall)
    static let defaultMarker = Presets(colors: ["gold", "green", "#f472b6"], color: 0, sizes: [14, 22, 32], size: 1)
    static let defaultBrush = Presets(colors: ["ink", "blue", "red"], color: 0, sizes: [3, 5, 9], size: 1).widened(finerBrush)
    static let defaultPencil = Presets(colors: ["ink", "#4b5563", "blue"], color: 0, sizes: [2, 3.5, 6], size: 1).widened(finerPencil)
    /// The thicknesses below the three each writing pen started with (the author, 2026-11-09: "smaller font
    /// options for the pen"). None under the format's size of 1, which every device reads; the pencil's stop
    /// at what PencilKit's pencil can draw (its least, 2.4 points, is size 1.2).
    static let finerBall = [1.0, 1.4]
    static let finerBrush = [1.5, 2.2]
    static let finerPencil = [1.2, 1.6]
    /// The Shapes tool's outline colours and widths; its tape's colours and widths (a line of writing
    /// is about 32 units high on lined paper's 40).
    static let shapeRange = 1.0...30.0
    static let tapeRange = DrawingTape.sizes
    static let defaultShape = Presets(colors: ["ink", "blue", "red"], color: 0, sizes: [2, 4, 8], size: 1)
    static let defaultTape = Presets(colors: DrawingTape.defaultColors, color: 0, sizes: [20, 34, 52], size: 1)

    var mode: Mode = .ball
    /// The tool before this one, for double-tap's "switch back".
    var previous: Mode = .ball
    var pen = defaultPen
    var ball = defaultBall
    var brush = defaultBrush
    var pencil = defaultPencil
    var marker = defaultMarker
    /// Each pen's feel (the pencil has none, as in GoodNotes).
    var penFeel = Feel()
    var ballFeel = Feel()
    var brushFeel = Feel()
    var markerFeel = Feel()
    /// GoodNotes' highlighter "Draw in Straight Line": however the hand wanders, a straight line
    /// from where it starts to where it ends.
    var straightMarker = false
    var eraserStyle: EraserStyle = .precise
    var eraser = Presets(colors: ["ink"], color: 0, sizes: [10, 24, 48], size: 1)
    var eraseFilter: EraseFilter = .everything
    /// GoodNotes' Auto-deselect: once the eraser lifts, back to the tool before it (SelectionTools.swift).
    var autoDeselect = false
    var lassoStyle: LassoStyle = .freehand
    /// GoodNotes' Included in Selection: what the lasso takes (`LassoKind`, SelectionTools.swift).
    var lassoInk = true
    var lassoMarker = true
    var lassoText = true
    /// Draw and hold: a stroke held still at its end becomes a straight line or a shape.
    var snapShapes = true
    /// The Shapes tool: outline colours and widths, the kind it draws (`auto`: draw it and it's made
    /// clean; else drag it out), and the fill a closed one gets (nil: none).
    var shape = defaultShape
    var shapeKind = "auto"
    var shapeFill: String?
    /// The Tape tool: colours and widths, the pattern ("" solid), and straight or following the hand.
    var tape = defaultTape
    var tapePattern = ""
    var tapeStraight = true
    /// Included in Selection's shapes and tape.
    var lassoShapes = true
    var lassoTape = true
    /// GoodNotes' Pen Gestures (PenGestures.swift), on as there: scribbling over writing with a pen
    /// erases it; a loop drawn round writing, then held on, chooses it with the lasso.
    var scribbleErase = true
    var circleLasso = true
    /// The laser pointer's dot or trail.
    var laserStyle: LaserStyle = .dot
    /// GoodNotes' "Disconnect Apple Pencil": a finger writes in the iPad's box (DrawingInput). This
    /// device's, like the rest of the set (pen sets keep only the presets).
    var fingerDraws = false
    /// Colours picked from the colour wheel lately, newest first, for any tool.
    var recent: [String] = []
    /// The Text tool's style for new boxes: the saved default each time the box opens (Save as
    /// Default keeps a new one), not kept with the pens.
    var text = TextStyle.saved()
    /// GoodNotes' Pin Text Tool: stay on the Text tool after a box is made, rather than going back to
    /// the lasso; off again once another tool is chosen.
    var pinText = false
    /// The drawing's own: not kept with the pens.
    var paper = "plain"
    var width = 1000
    var height = 700

    var color: String { (mode == .eraser || mode == .lasso || mode == .text || mode == .laser ? ball : presets).currentColor }
    var size: Double { presets.currentSize }
    /// What a stroke is saved as in the shared format: the ball pen's even line is a pen stroke at one pressure.
    var strokeTool: String {
        switch mode {
        case .marker: "marker"
        case .brush: "brush"
        case .pencil: "pencil"
        default: "pen"
        }
    }
    /// The chosen thickness preset's line style, as the format keeps it (nil when solid).
    var dash: String? {
        guard Self.styledModes.contains(mode), presets.currentStyle != .solid else { return nil }
        return presets.currentStyle.rawValue
    }
    /// The tool in hand writes (a pen, the brush, the pencil or the highlighter).
    var writing: Bool { Self.writingModes.contains(mode) }

    /// The chosen tool's presets (the eraser has sizes only; the lasso has none, and shows the pen's,
    /// the ball pen's).
    var presets: Presets {
        get { presets(mode) }
        set {
            switch mode {
            case .pen: pen = newValue
            case .ball: ball = newValue
            case .brush: brush = newValue
            case .pencil: pencil = newValue
            case .marker: marker = newValue
            case .eraser: eraser = newValue
            case .shapes: shape = newValue
            case .tape: tape = newValue
            case .lasso, .text, .laser: break
            }
        }
    }

    func presets(_ mode: Mode) -> Presets {
        switch mode {
        case .pen: pen
        case .ball, .lasso, .text, .laser: ball
        case .brush: brush
        case .pencil: pencil
        case .marker: marker
        case .eraser: eraser
        case .shapes: shape
        case .tape: tape
        }
    }

    static func range(_ mode: Mode) -> ClosedRange<Double> {
        switch mode {
        case .pen, .brush, .lasso, .text, .laser: penRange
        case .ball: ballRange
        case .pencil: pencilRange
        case .marker: markerRange
        case .eraser: eraserRange
        case .shapes: shapeRange
        case .tape: tapeRange
        }
    }

    /// The chosen pen's feel (the pencil's, eraser's and the rest are the defaults, unchanged).
    var feel: Feel {
        get { feel(mode) }
        set {
            switch mode {
            case .pen: penFeel = newValue
            case .ball: ballFeel = newValue
            case .brush: brushFeel = newValue
            case .marker: markerFeel = newValue
            default: break
            }
        }
    }

    func feel(_ mode: Mode) -> Feel {
        switch mode {
        case .pen: penFeel
        case .ball: ballFeel
        case .brush: brushFeel
        case .marker: markerFeel
        default: Feel()
        }
    }

    /// Sets the line style of the chosen tool's thickness preset (pens and the brush only).
    mutating func setStyle(_ style: LineStyle, at slot: Int) {
        guard Self.styledModes.contains(mode), presets.styles.indices.contains(slot) else { return }
        presets.styles[slot] = style
    }

    // MARK: Choosing

    /// The tool a choice of `mode` takes up: the fountain pen's is the ball pen, the one pen now.
    static func offered(_ mode: Mode) -> Mode { mode == .pen ? .ball : mode }
    /// The tools the box offers (its toolbar and the squeeze palette), the same on the Mac and the
    /// iPad: every one but the fountain pen.
    static let offeredModes: [Mode] = Mode.allCases.filter { $0 != .pen }

    mutating func select(_ chosen: Mode) {
        let next = Self.offered(chosen)
        guard next != mode else { return }
        if mode == .text { pinText = false }
        previous = mode
        mode = next
    }

    /// Apple Pencil's double-tap: to the eraser, and back to the tool it came from.
    mutating func toggleEraser() {
        if mode == .eraser { select(previous == .eraser ? .ball : previous) } else { select(.eraser) }
    }

    /// Double-tap set to "switch between current tool and last used".
    mutating func switchToPrevious() {
        select(previous == mode ? (writing && mode != .marker ? .eraser : .ball) : previous)
    }

    // MARK: Colour presets

    mutating func setColor(_ color: String, at slot: Int) {
        guard DrawingFormat.isColor(color), presets.colors.indices.contains(slot) else { return }
        presets.colors[slot] = color
        presets.color = slot
    }

    /// Adds a preset after the last, and chooses it.
    mutating func addColor(_ color: String) {
        guard DrawingFormat.isColor(color), presets.colors.count < Self.maxColors else { return }
        presets.colors.append(color)
        presets.color = presets.colors.count - 1
    }

    mutating func removeColor(at slot: Int) {
        guard presets.colors.count > 1, presets.colors.indices.contains(slot) else { return }
        presets.colors.remove(at: slot)
        if presets.color > slot { presets.color -= 1 }
        presets.color = min(presets.color, presets.colors.count - 1)
    }

    /// Moves a preset one place left (-1) or right (+1), keeping it chosen if it was.
    mutating func moveColor(at slot: Int, by offset: Int) {
        let to = slot + offset
        guard presets.colors.indices.contains(slot), presets.colors.indices.contains(to) else { return }
        presets.colors.swapAt(slot, to)
        if presets.color == slot { presets.color = to } else if presets.color == to { presets.color = slot }
    }

    mutating func restoreColors() {
        switch mode {
        case .pen: pen.colors = Self.defaultPen.colors; pen.color = 0
        case .ball: ball.colors = Self.defaultBall.colors; ball.color = 0
        case .brush: brush.colors = Self.defaultBrush.colors; brush.color = 0
        case .pencil: pencil.colors = Self.defaultPencil.colors; pencil.color = 0
        case .marker: marker.colors = Self.defaultMarker.colors; marker.color = 0
        case .shapes: shape.colors = Self.defaultShape.colors; shape.color = 0
        case .tape: tape.colors = Self.defaultTape.colors; tape.color = 0
        case .eraser, .lasso, .text, .laser: break
        }
    }

    /// Keeps a colour from the colour wheel among the recent ones.
    mutating func remember(_ color: String) {
        guard DrawingFormat.isHex(color), !Palette.colors.contains(color) else { return }
        recent = Array(([color] + recent.filter { $0 != color }).prefix(10))
    }

    // MARK: Thickness presets

    mutating func setSize(_ size: Double, at slot: Int) {
        guard presets.sizes.indices.contains(slot) else { return }
        let range = Self.range(mode)
        presets.sizes[slot] = DrawingFormat.round1(min(range.upperBound, max(range.lowerBound, size)))
        presets.size = slot
    }

    /// The style pasted words take: the Text tool's, in the pen's colour while writing.
    var pasteStyle: TextStyle {
        var style = text
        if writing, mode != .marker { style.color = color }
        return style
    }

    // MARK: Keeping

    enum CodingKeys: String, CodingKey {
        case mode, previous, pen, ball, brush, pencil, marker, eraserStyle, eraser, recent, eraseFilter, lassoStyle, snapShapes, lassoInk,
             lassoMarker, lassoText, penFeel, ballFeel, brushFeel, markerFeel, straightMarker
        case shape, shapeKind, shapeFill, tape, tapePattern, tapeStraight, lassoShapes, lassoTape
        case autoDeselect
        case scribbleErase, circleLasso, laserStyle, fingerDraws
    }
    init() {}

    /// Reads what it can, so a set saved by an older build (or a damaged one) still opens.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A set saved with the fountain pen in hand (or before the ball pen had a button of its own,
        // with "penStyle") opens with the ball pen, the one pen now.
        mode = Self.offered((try? c.decode(Mode.self, forKey: .mode)) ?? .ball)
        previous = Self.offered((try? c.decode(Mode.self, forKey: .previous)) ?? .ball)
        // The laser pointer writes nothing, so a box never opens with it in hand: the tool before it.
        if previous == .laser { previous = .ball }
        if mode == .laser { mode = previous }
        eraserStyle = (try? c.decode(EraserStyle.self, forKey: .eraserStyle)) ?? .precise
        eraseFilter = (try? c.decode(EraseFilter.self, forKey: .eraseFilter)) ?? .everything
        lassoStyle = (try? c.decode(LassoStyle.self, forKey: .lassoStyle)) ?? .freehand
        lassoInk = (try? c.decode(Bool.self, forKey: .lassoInk)) ?? true
        lassoMarker = (try? c.decode(Bool.self, forKey: .lassoMarker)) ?? true
        lassoText = (try? c.decode(Bool.self, forKey: .lassoText)) ?? true
        lassoShapes = (try? c.decode(Bool.self, forKey: .lassoShapes)) ?? true
        lassoTape = (try? c.decode(Bool.self, forKey: .lassoTape)) ?? true
        // Included in Selection keeps something: a set saved with all of them off takes everything
        // (one saved before shapes and tape were kinds, with its three off, too).
        let beforeShapes = !c.contains(.lassoShapes) && !c.contains(.lassoTape)
        if !lassoInk, !lassoMarker, !lassoText, beforeShapes || (!lassoShapes && !lassoTape) {
            (lassoInk, lassoMarker, lassoText, lassoShapes, lassoTape) = (true, true, true, true, true)
        }
        autoDeselect = (try? c.decode(Bool.self, forKey: .autoDeselect)) ?? false
        snapShapes = (try? c.decode(Bool.self, forKey: .snapShapes)) ?? true
        scribbleErase = (try? c.decode(Bool.self, forKey: .scribbleErase)) ?? true
        circleLasso = (try? c.decode(Bool.self, forKey: .circleLasso)) ?? true
        laserStyle = (try? c.decode(LaserStyle.self, forKey: .laserStyle)) ?? .dot
        fingerDraws = (try? c.decode(Bool.self, forKey: .fingerDraws)) ?? false
        pen = Self.clean(try? c.decode(Presets.self, forKey: .pen), fallback: Self.defaultPen, range: Self.penRange)
        // A set from before the ball pen starts its colours from the pen's.
        let ballDefault = c.contains(.ball) ? Self.defaultBall : Presets(colors: pen.colors, color: pen.color, sizes: Self.defaultBall.sizes, size: Self.defaultBall.size, styles: Self.defaultBall.styles)
        ball = Self.clean(try? c.decode(Presets.self, forKey: .ball), fallback: ballDefault, range: Self.ballRange).widened(Self.finerBall)
        brush = Self.clean(try? c.decode(Presets.self, forKey: .brush), fallback: Self.defaultBrush, range: Self.penRange).widened(Self.finerBrush)
        pencil = Self.clean(try? c.decode(Presets.self, forKey: .pencil), fallback: Self.defaultPencil, range: Self.pencilRange, styled: false).widened(Self.finerPencil)
        marker = Self.clean(try? c.decode(Presets.self, forKey: .marker), fallback: Self.defaultMarker, range: Self.markerRange, styled: false)
        let eraserDefault = DrawingTools().eraser
        eraser = Self.clean(try? c.decode(Presets.self, forKey: .eraser), fallback: eraserDefault, range: Self.eraserRange, styled: false)
        recent = ((try? c.decode([String].self, forKey: .recent)) ?? []).filter(DrawingFormat.isHex).prefix(10).map { $0 }
        penFeel = (try? c.decode(Feel.self, forKey: .penFeel)) ?? Feel()
        ballFeel = (try? c.decode(Feel.self, forKey: .ballFeel)) ?? Feel()
        brushFeel = (try? c.decode(Feel.self, forKey: .brushFeel)) ?? Feel()
        markerFeel = (try? c.decode(Feel.self, forKey: .markerFeel)) ?? Feel()
        straightMarker = (try? c.decode(Bool.self, forKey: .straightMarker)) ?? false
        shape = Self.clean(try? c.decode(Presets.self, forKey: .shape), fallback: Self.defaultShape, range: Self.shapeRange, styled: false)
        tape = Self.clean(try? c.decode(Presets.self, forKey: .tape), fallback: Self.defaultTape, range: Self.tapeRange, styled: false)
        let kind = (try? c.decode(String.self, forKey: .shapeKind)) ?? "auto"
        shapeKind = DrawingShapes.toolKinds.contains { $0.key == kind } ? kind : "auto"
        shapeFill = (try? c.decodeIfPresent(String.self, forKey: .shapeFill)).flatMap { $0 }.flatMap { DrawingFormat.isColor($0) ? $0 : nil }
        let pattern = (try? c.decode(String.self, forKey: .tapePattern)) ?? ""
        tapePattern = DrawingTape.patternKeys.contains(pattern) ? pattern : ""
        tapeStraight = (try? c.decode(Bool.self, forKey: .tapeStraight)) ?? true
    }

    /// A preset's dot in a toolbar or the ink bar, as wide as the line it draws (within what fits).
    static func dot(_ size: Double, _ mode: Mode) -> Double {
        let factor = switch mode {
        case .pen, .ball, .brush, .lasso, .text, .shapes, .laser: 1.7
        case .pencil: 2.0
        case .marker: 0.5
        case .eraser, .tape: 0.42
        }
        return min(24, max(1.5, size * factor))
    }

    static func clean(_ p: Presets?, fallback: Presets, range: ClosedRange<Double>, styled: Bool = true) -> Presets {
        guard var p else { return fallback }
        p.colors = Array(p.colors.filter(DrawingFormat.isColor).prefix(maxColors))
        if p.colors.isEmpty { p.colors = fallback.colors }
        p.sizes = (3...5).contains(p.sizes.count) && p.sizes.allSatisfy(\.isFinite)
            ? p.sizes.map { min(range.upperBound, max(range.lowerBound, $0)) } : fallback.sizes
        p.color = min(max(0, p.color), p.colors.count - 1)
        p.size = min(max(0, p.size), p.sizes.count - 1)
        if !styled || p.styles.count != p.sizes.count { p.styles = Array(repeating: .solid, count: p.sizes.count) }
        return p
    }

    static let defaultsKey = "drawingTools"
    static let paperKey = "drawingPaper"
    /// Off: drawings are on white paper in Dark Mode too (as in GoodNotes). On: dark paper there.
    static let darkPaperKey = "drawingDarkPaper"
    /// Dim paper (the newcomer walkthrough's idea 24): the drawing box's page dark whatever the
    /// system appearance, for a dim room at church. This device's view only: the ink is saved as
    /// written, and the pictures of drawings elsewhere keep following Dark Mode.
    static let dimPaperKey = "drawingDimPaper"

    static func load(_ defaults: UserDefaults = .standard) -> DrawingTools {
        var tools = defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(DrawingTools.self, from: $0) } ?? DrawingTools()
        if let paper = defaults.string(forKey: paperKey), DrawingFormat.papers.contains(paper) { tools.paper = paper }
        return tools
    }

    /// Compares only the preferences persisted by `save()` (ignoring per-drawing page/text state),
    /// avoiding double `JSONEncoder().encode` allocations on every tool update.
    func sameSavedSettings(as other: DrawingTools) -> Bool {
        var a = self, b = other
        a.text = b.text
        a.pinText = b.pinText
        a.paper = b.paper
        a.width = b.width
        a.height = b.height
        return a == b
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    /// The preset grid in the colour popover: the six colours the web app has, greys and brown,
    /// then ten hues from deep to light.
    enum Palette {
        static let colors = [
            "ink", "#000000", "#4b5563", "#9ca3af", "#78350f", "blue", "red", "green", "gold", "purple",
            "#991b1b", "#9a3412", "#92400e", "#854d0e", "#166534", "#115e59", "#075985", "#1e40af", "#5b21b6", "#9d174d",
            "#dc2626", "#ea580c", "#d97706", "#ca8a04", "#16a34a", "#0d9488", "#0284c7", "#2563eb", "#7c3aed", "#db2777",
            "#f87171", "#fb923c", "#fbbf24", "#facc15", "#4ade80", "#2dd4bf", "#38bdf8", "#60a5fa", "#a78bfa", "#f472b6",
        ]
        static let columns = 10

        static func name(_ color: String) -> String {
            switch color {
            case "ink": "Ink"
            case "gold": "Yellow"
            case "blue", "red", "green", "purple": color.capitalized
            default: color.uppercased()
            }
        }
    }
}

extension DrawingTools.Presets: Codable {
    private enum Keys: String, CodingKey { case colors, color, sizes, size, styles }

    /// Line styles are read when there's one for each thickness; a set from before them is all solid.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        colors = try c.decode([String].self, forKey: .colors)
        color = try c.decode(Int.self, forKey: .color)
        sizes = try c.decode([Double].self, forKey: .sizes)
        size = try c.decode(Int.self, forKey: .size)
        let styles = (try? c.decode([DrawingTools.LineStyle].self, forKey: .styles)) ?? []
        self.styles = styles.count == sizes.count ? styles : Array(repeating: .solid, count: sizes.count)
    }

    /// The styles only when one isn't solid, so presets (and pen sets) without them are kept as before.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(colors, forKey: .colors)
        try c.encode(color, forKey: .color)
        try c.encode(sizes, forKey: .sizes)
        try c.encode(size, forKey: .size)
        if styles.contains(where: { $0 != .solid }) { try c.encode(styles, forKey: .styles) }
    }
}
