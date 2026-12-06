import CoreGraphics
import Foundation

/// The web app's handwriting format (server/drawings.py, src/drawing.ts), so drawings move between
/// the two: strokes in a space 1000 units wide, or wider when room was added at the sides (up to
/// 6000), each point [x, y, pressure 0–1]; and words pasted onto the page (DrawingTexts).
struct DrawingData: Equatable, Sendable {
    struct Stroke: Equatable, Hashable, Sendable {
        var tool: String  // "pen" | "brush" | "pencil" | "marker" (DrawingFormat.tools)
        var color: String  // a key of DrawingFormat.colors, or a custom colour as "#rrggbb"
        var size: Double
        var points: [[Double]]
        /// GoodNotes' line style (2026-10-08): "dashed" or "dotted"; nil for a solid line, stored
        /// only when set, so a solid stroke is saved as before. Pens and the brush only.
        var dash: String? = nil
        /// Optional audio timestamp offset in seconds when written during live Sermon Audio Replay
        /// (Wave 6 Design 1, Decision 214). Stored under key `"t"` only when non-nil so existing strokes
        /// serialize identically byte-for-byte.
        var recordedAtOffset: Double? = nil
    }
    /// A text box on the page (2026-10-06), pasted (a verse copied from the chapter with its
    /// reference) or typed with the Text tool: a box `width` units wide with its top left at x, y,
    /// its words `size` units high, wrapped to the box's width (DrawingTexts lays it out, as
    /// server/drawings.py does). The rest is GoodNotes' formatting, each stored only when it isn't
    /// the default, so a plain pasted verse is stored as before.
    struct Text: Equatable, Hashable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        var size: Double
        var color: String
        var text: String
        /// classic (Palatino), modern (Helvetica Neue) or technical (Menlo), as GoodNotes' three.
        var font = "classic"
        var bold = false
        var italic = false
        var underline = false
        var strike = false
        /// left, center, right or justify.
        var align = "left"
        /// Line height, in sizes (0.8–3).
        var spacing = 1.25
        /// "", bullet or number: every paragraph a list item.
        var list = ""
        /// Textbox Style: a colour behind the words, an outline (drawn when it has a width), a soft
        /// shadow below, round corners, and the room between the box's edge and its words (GoodNotes'
        /// 10 pt, here 16 units).
        var fill: String?
        var border: String?
        var borderWidth = 0.0
        var radius = 0.0
        var padding = 16.0
        var shadow = false
        /// Turned this many degrees clockwise about the box's centre (-180–180).
        var angle = 0.0
        /// The box's least height, when it was dragged taller than its words need.
        var height: Double?
        /// Over the ink (GoodNotes' Front) rather than under it (Back).
        var front = false
        /// Locked in place: not moved, resized or turned, nor taken by the lasso.
        var locked = false
        /// A verse quote shown as a verse card (VerseCards.swift), and folded to its reference.
        /// Stored only when set, as the flags above are.
        var card = false
        var folded = false
        /// A verse put on the page (PagePassage.swift, 2026-10-17): the words' first word is the
        /// verse's number, hung in the box's left margin beside them. Stored only when set; a build
        /// before it shows the number at the start of the words.
        var verseNumber = false
        /// A photo put on the page (PagePhotos.swift, lane page-photos): the `PagePhoto` it shows,
        /// drawn fitted in the box instead of words, which stay empty. Stored only when set.
        var photo: String? = nil
        var isPhoto: Bool { photo != nil }
        /// A photo's crop (PhotoCrop.swift, lane photo-crop): the outline of what's kept, as x, y
        /// pairs from 0 to 1 across and down the whole photo; four corners for a Rectangle, five or
        /// more for a Freehand loop. The box shows only that part. Stored only when set.
        var crop: [Double]? = nil
    }
    var v = 1
    var width = 1000
    var height: Int
    var paper: String  // "plain" | "lined" | "grid" | "dotted"
    var strokes: [Stroke]
    /// Stored only when there are some, so a drawing without words is saved as before.
    var texts: [Text] = []
    /// The Shapes tool's shapes and the Tape tool's strips (DrawingShapes, DrawingTape), stored
    /// only when there are some, as texts are.
    var shapes: [Shape] = []
    var tapes: [Tape] = []
}

extension DrawingData: Codable {
    private enum Keys: String, CodingKey { case v, width, height, paper, strokes, texts, shapes, tapes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        v = try c.decode(Int.self, forKey: .v)
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 1000
        height = try c.decode(Int.self, forKey: .height)
        paper = try c.decode(String.self, forKey: .paper)
        strokes = try c.decode([Stroke].self, forKey: .strokes)
        texts = try c.decodeIfPresent([Text].self, forKey: .texts) ?? []
        shapes = try c.decodeIfPresent([Shape].self, forKey: .shapes) ?? []
        tapes = try c.decodeIfPresent([Tape].self, forKey: .tapes) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(v, forKey: .v)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(paper, forKey: .paper)
        try c.encode(strokes, forKey: .strokes)
        if !texts.isEmpty { try c.encode(texts, forKey: .texts) }
        if !shapes.isEmpty { try c.encode(shapes, forKey: .shapes) }
        if !tapes.isEmpty { try c.encode(tapes, forKey: .tapes) }
    }
}

extension DrawingData.Stroke: Codable {
    private enum Keys: String, CodingKey { case tool, color, size, points, dash, t }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        tool = try c.decode(String.self, forKey: .tool)
        color = try c.decode(String.self, forKey: .color)
        size = try c.decode(Double.self, forKey: .size)
        points = try c.decode([[Double]].self, forKey: .points)
        dash = try c.decodeIfPresent(String.self, forKey: .dash)
        if let rawOffset = try c.decodeIfPresent(Double.self, forKey: .t) {
            guard rawOffset.isFinite, (0...86400).contains(rawOffset) else {
                throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "Stroke audio timestamp must be finite and within 0...86400")
            }
            recordedAtOffset = (rawOffset * 100).rounded() / 100
        } else {
            recordedAtOffset = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(tool, forKey: .tool)
        try c.encode(color, forKey: .color)
        try c.encode(size, forKey: .size)
        try c.encode(points, forKey: .points)
        try c.encodeIfPresent(dash, forKey: .dash)
        if let offset = recordedAtOffset, offset.isFinite, (0...86400).contains(offset) {
            try c.encode((offset * 100).rounded() / 100, forKey: .t)
        }
    }
}

extension DrawingData.Text: Codable {
    private enum Keys: String, CodingKey {
        case x, y, width, size, color, text, font, bold, italic, underline, strike, align, spacing, list, fill, border, borderWidth, radius,
             padding, shadow, angle, height, front, locked, card, folded, verseNumber, photo, crop
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        size = try c.decode(Double.self, forKey: .size)
        color = try c.decode(String.self, forKey: .color)
        text = try c.decode(String.self, forKey: .text)
        font = try c.decodeIfPresent(String.self, forKey: .font) ?? "classic"
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        strike = try c.decodeIfPresent(Bool.self, forKey: .strike) ?? false
        align = try c.decodeIfPresent(String.self, forKey: .align) ?? "left"
        spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? 1.25
        list = try c.decodeIfPresent(String.self, forKey: .list) ?? ""
        fill = try c.decodeIfPresent(String.self, forKey: .fill)
        border = try c.decodeIfPresent(String.self, forKey: .border)
        borderWidth = try c.decodeIfPresent(Double.self, forKey: .borderWidth) ?? 0
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? 16
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? false
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0
        height = try c.decodeIfPresent(Double.self, forKey: .height)
        front = try c.decodeIfPresent(Bool.self, forKey: .front) ?? false
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        card = try c.decodeIfPresent(Bool.self, forKey: .card) ?? false
        folded = try c.decodeIfPresent(Bool.self, forKey: .folded) ?? false
        verseNumber = try c.decodeIfPresent(Bool.self, forKey: .verseNumber) ?? false
        photo = try c.decodeIfPresent(String.self, forKey: .photo)
        crop = try c.decodeIfPresent([Double].self, forKey: .crop)
    }

    /// Only what isn't the default, as server/drawings.py keeps it.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(size, forKey: .size)
        try c.encode(color, forKey: .color)
        try c.encode(text, forKey: .text)
        if font != "classic" { try c.encode(font, forKey: .font) }
        if bold { try c.encode(true, forKey: .bold) }
        if italic { try c.encode(true, forKey: .italic) }
        if underline { try c.encode(true, forKey: .underline) }
        if strike { try c.encode(true, forKey: .strike) }
        if align != "left" { try c.encode(align, forKey: .align) }
        if spacing != 1.25 { try c.encode(spacing, forKey: .spacing) }
        if !list.isEmpty { try c.encode(list, forKey: .list) }
        try c.encodeIfPresent(fill, forKey: .fill)
        try c.encodeIfPresent(border, forKey: .border)
        if borderWidth != 0 { try c.encode(borderWidth, forKey: .borderWidth) }
        if radius != 0 { try c.encode(radius, forKey: .radius) }
        if padding != 16 { try c.encode(padding, forKey: .padding) }
        if shadow { try c.encode(true, forKey: .shadow) }
        if angle != 0 { try c.encode(angle, forKey: .angle) }
        try c.encodeIfPresent(height, forKey: .height)
        if front { try c.encode(true, forKey: .front) }
        if locked { try c.encode(true, forKey: .locked) }
        if card { try c.encode(true, forKey: .card) }
        if folded { try c.encode(true, forKey: .folded) }
        if verseNumber { try c.encode(true, forKey: .verseNumber) }
        try c.encodeIfPresent(photo, forKey: .photo)
        try c.encodeIfPresent(crop, forKey: .crop)
    }
}

enum DrawingFormat {
    /// The page's usual width, which fits the box at 100%.
    static let width = 1000.0
    static let lineGap = 40
    static let maxWidth = 6000
    /// The tallest page there is (lane tall-pages, 2026-11-21: four times the 6,000 it was).
    static let maxHeight = 24_000
    /// The tallest page before lane tall-pages, which every older build reads and no older build can
    /// pass. Three things stay on it, because stored pages were laid out by it: where a continuation
    /// page joins a parent that never grew (`LeafContinuation.limit`), a page's height read from its
    /// ink unless the page is tall (`WritingLeaves.drawing`), and how tall a page starts (sermon
    /// templates, a verse page, a photo's fitted size). A page passes it only when he grows it.
    static let oldMaxHeight = 6000
    /// The most pixels the lasso's lifted picture holds: what everything on a page `oldMaxHeight` tall,
    /// lifted at once, came to. (A room's ink picture needs no budget: rooms stay within the old limit.)
    static let pictureBudget = 24_000_000.0

    /// The longest side a picture PencilKit draws may have, in pixels: one of its framebuffers, with
    /// room to spare. PencilKit draws a long picture in pieces as long as the device's largest
    /// texture plus two pixels, and Metal then aborts the app (`MTLTextureDescriptor has height (8194)
    /// greater than the maximum allowed size of 8192` under `PKDrawing.image(from:scale:)`, the
    /// simulator's limit; an iPad's is 16,384). On 2026-11-22 the lasso bench chose everything on a
    /// page 24,000 units tall and the app was gone, at 24,000 pixels and again at 16,000. Which
    /// lengths fail isn't documented, so nothing is asked for that needs a second piece anywhere.
    static let pictureMaxSide = 8_000.0

    /// The scale to draw a picture `size` points big at, `wanted` unless that passes the budget or
    /// makes a side longer than `maxSide`: then the largest scale that keeps inside both (the picture
    /// is a little softer, never bigger).
    static func pictureScale(_ wanted: CGFloat, for size: CGSize, budget: Double = pictureBudget, maxSide: Double = pictureMaxSide) -> CGFloat {
        let (w, h) = (Double(size.width), Double(size.height)), area = w * h
        guard wanted > 0, w > 0, h > 0, area.isFinite else { return wanted }
        return CGFloat(min(Double(wanted), (budget / area).squareRoot(), maxSide / max(w, h)))
    }
    static let maxStrokes = 10_000
    static let maxPoints = 400_000
    static let maxTexts = 200
    /// The most a pasted text holds, in characters (Unicode scalars, as Python counts them).
    static let maxTextLength = 5000
    static let textSizes = 8.0...120.0
    static let leastTextWidth = 40.0
    static let textFonts: Set<String> = ["classic", "modern", "technical"]
    static let textAligns: Set<String> = ["left", "center", "right", "justify"]
    static let textLists: Set<String> = ["", "bullet", "number"]
    static let textSpacings = 0.8...3.0
    static let textPaddings = 0.0...60.0
    static let textRadii = 0.0...100.0
    static let textBorders = 0.0...20.0
    /// What one More room adds, on whichever side.
    static let roomStep = 300
    /// The fountain and ball pens' strokes are "pen" (the ball pen's at one pressure); the brush
    /// pen and the pencil are their own (2026-10-08, DrawingStyles.swift).
    static let tools: Set<String> = ["pen", "brush", "pencil", "marker"]
    /// Line styles, and the tools that take one.
    static let dashes: Set<String> = ["dashed", "dotted"]
    static let dashedTools: Set<String> = ["pen", "brush"]
    static let papers: Set<String> = ["plain", "lined", "grid", "dotted"]
    /// A zone's page or a study board's open area (lane study-board-zones): blank paper whose name no
    /// build before the lane knows, so such a build can't read the page's space and shows it as made
    /// on a newer version, read-only (`unsupportedLeafPages`), and never writes on it. It is checked
    /// by its own path (`checkedZone`); every other page keeps the ordinary one.
    static let zonePaper = "zone"
    /// A zone's papers (the author, 2026-11-30, "Keep all tools"): blank by default, or lined, grid or dotted
    /// as "zone-lined", "zone-grid", "zone-dotted". No build before the lane knows any of them, so each
    /// keeps a zone page read-only there.
    static let zonePapers: Set<String> = [zonePaper, "zone-lined", "zone-grid", "zone-dotted"]
    static func isZone(_ paper: String) -> Bool { zonePapers.contains(paper) }
    /// Whether a page grows by itself as ink reaches its foot (and gets room under its ink as it opens on
    /// the iPad): every page but a zone's, which grows only by Add room or a corner drag on the board.
    static func growsByItself(_ paper: String) -> Bool { !isZone(paper) }
    /// The ruling a paper is drawn with: a zone paper's own ("zone" is plain, "zone-lined" lined, …),
    /// every other paper itself.
    static func ruling(_ paper: String) -> String {
        guard isZone(paper) else { return paper }
        return paper == zonePaper ? "plain" : String(paper.dropFirst("zone-".count))
    }
    /// A zone's paper for a ruling chosen in the drawing box's Paper menu ("plain" is the blank "zone").
    static func zonePaper(ruling: String) -> String {
        papers.contains(ruling) && ruling != "plain" ? "zone-" + ruling : zonePaper
    }
    /// How wide and tall a zone page may be (a zone is drawn at any size he gives it on the board).
    static let zoneWidths = 200...6000
    static let zoneHeights = 100...24_000
    /// Where a zone page's ink may stand, in its own units from its top left: one whole sheet on every
    /// side of it, so ink that ran past the zone's edge (left of it, above it, past its foot) is kept
    /// exactly where it was drawn. Past this a point is refused, never moved.
    static let zoneReach = (x: Double(-maxWidth)...Double(2 * maxWidth), y: Double(-maxHeight)...Double(2 * maxHeight))
    /// Dotted paper's dots: one where the grid's lines would cross, this wide a radius.
    static let dotRadius = 2.0

    /// Dotted paper's dots on a page this size (every `lineGap` units, none on the edges).
    static func paperDots(width: Double, height: Double, gap: Double = Double(lineGap)) -> [CGPoint] {
        guard gap >= 1 else { return [] }
        return stride(from: gap, to: height, by: gap).flatMap { y in stride(from: gap, to: width, by: gap).map { CGPoint(x: $0, y: y) } }
    }
    /// Light-paper and dark-paper shades, as on the web.
    static let colors: [String: (light: String, dark: String)] = [
        "ink": ("#1f2a25", "#e6ede8"), "blue": ("#2f6fb5", "#82b4ec"), "red": ("#c0392b", "#f08b7f"),
        "green": ("#2f7d4f", "#82cf9d"), "gold": ("#d9a900", "#e3c25a"), "purple": ("#7b4fb3", "#bb9de8"),
    ]
    static let colorOrder = ["ink", "blue", "red", "green", "gold", "purple"]
    /// The web app's paper (and the SVG made for Markdown, which matches server/drawings.py).
    static let paperColors = (light: (fill: "#fffdf8", rule: "#e3e8e1"), dark: (fill: "#1d2723", rule: "#33413b"))
    /// The native app's paper: white, as GoodNotes has it, unless dark paper is asked for.
    static let nativePaper = (light: (fill: "#ffffff", rule: "#dfe4ea"), dark: paperColors.dark)

    /// A colour a stroke can have: one of the named ones, or any colour as lowercase "#rrggbb".
    static func isColor(_ color: String) -> Bool { colors[color] != nil || isHex(color) }

    static func isHex(_ color: String) -> Bool {
        color.count == 7 && color.first == "#" && color.dropFirst().allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// A stroke colour's light-paper and dark-paper shades. A named colour has its own pair; a
    /// custom one keeps its colour on light paper and is lightened for dark paper.
    static func shades(_ color: String) -> (light: String, dark: String) {
        if let named = colors[color] { return named }
        guard isHex(color) else { return colors["ink"]! }
        return (color, darkShade(color))
    }

    /// The dark-paper shade of a custom colour: the same hue, with a dark colour made light enough
    /// to read on dark paper (server/drawings.py `dark_shade`, src/drawing.ts `darkShade`).
    static func darkShade(_ hex: String) -> String {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        let r = Double((v >> 16) & 0xff) / 255, g = Double((v >> 8) & 0xff) / 255, b = Double(v & 0xff) / 255
        let high = max(r, g, b), low = min(r, g, b)
        let l = (high + low) / 2
        guard l < 0.6 else { return hex }
        let d = high - low
        let s = d == 0 ? 0 : d / (1 - abs(2 * l - 1))
        var h = 0.0
        if d > 0 {
            if high == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if high == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h = (h * 60 + 360).truncatingRemainder(dividingBy: 360)
        }
        let l2 = 0.95 - l * 0.5
        let c = (1 - abs(2 * l2 - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l2 - c / 2
        let (r1, g1, b1): (Double, Double, Double) = switch h {
        case ..<60: (c, x, 0)
        case ..<120: (x, c, 0)
        case ..<180: (0, c, x)
        case ..<240: (0, x, c)
        case ..<300: (x, 0, c)
        default: (c, 0, x)
        }
        func byte(_ v: Double) -> Int { Int(((v + m) * 255).rounded()).clamped(0, 255) }
        return String(format: "#%02x%02x%02x", byte(r1), byte(g1), byte(b1))
    }

    /// Checks a drawing as the server does and rounds it the same way (0.1 for coordinates and
    /// sizes, 0.01 for pressure), so either app can save what the other made.
    static func checked(_ d: DrawingData) throws -> DrawingData {
        if isZone(d.paper) { return try checkedZone(d) }
        return try checked(d, zone: false)
    }

    /// A zone page's check (lane study-board-zones): every limit of the ordinary check (strokes, points,
    /// texts, shapes, tapes, sizes, colours), its size 200–6000 by 100–24,000, and its ink anywhere in
    /// `zoneReach`. Never a clamp: a point past the reach is refused with the error said.
    static func checkedZone(_ d: DrawingData) throws -> DrawingData {
        guard isZone(d.paper) else { throw ScriptureError.invalid("Not a zone page") }
        return try checked(d, zone: true)
    }

    private static func checked(_ d: DrawingData, zone: Bool) throws -> DrawingData {
        func fail(_ why: String) -> ScriptureError { .invalid(why) }
        guard d.v == 1 else { throw fail("Unsupported drawing version") }
        if zone {
            guard zoneWidths.contains(d.width) else { throw fail("A zone's page must be 200–6000 wide") }
            guard zoneHeights.contains(d.height) else { throw fail("A zone's page must be 100–24,000 tall") }
        } else {
            guard (Int(width)...maxWidth).contains(d.width) else { throw fail("Drawing width must be 1000–6000") }
            guard (100...maxHeight).contains(d.height) else { throw fail("Drawing height must be 100–\(maxHeight)") }
            guard papers.contains(d.paper) else { throw fail("Unknown drawing paper") }
        }
        // Where a point or a box's corner may stand: on the page, or (a zone's) anywhere in its reach.
        let xs = zone ? zoneReach.x : 0...Double(d.width), ys = zone ? zoneReach.y : 0...Double(d.height)
        guard !d.strokes.isEmpty || !d.texts.isEmpty || !d.shapes.isEmpty || !d.tapes.isEmpty else { throw fail("Draw something first") }
        guard d.strokes.count <= maxStrokes else { throw fail("A drawing holds up to 10,000 strokes") }
        var total = 0
        var clean: [DrawingData.Stroke] = []
        for s in d.strokes {
            guard tools.contains(s.tool), isColor(s.color) else { throw fail("Unknown drawing tool or colour") }
            if let dash = s.dash, !(dashes.contains(dash) && dashedTools.contains(s.tool)) { throw fail("Unknown drawing line style") }
            guard s.size.isFinite, (1...60).contains(s.size) else { throw fail("Drawing stroke size is out of range") }
            guard (1...5000).contains(s.points.count) else { throw fail("A stroke needs 1–5,000 points") }
            total += s.points.count
            guard total <= maxPoints else { throw fail("This drawing is too detailed to save; split it into two") }
            let points = try s.points.map { p -> [Double] in
                guard p.count == 3, p.allSatisfy(\.isFinite), xs.contains(p[0]),
                      ys.contains(p[1]), (0...1).contains(p[2]) else {
                    throw fail("Drawing point is out of range")
                }
                return [round1(p[0]), round1(p[1]), (p[2] * 100).rounded() / 100]
            }
            var cleanOffset: Double? = nil
            if let t = s.recordedAtOffset {
                guard t.isFinite, (0...86400).contains(t) else {
                    throw fail("Stroke audio timestamp must be between 0 and 86,400 seconds")
                }
                cleanOffset = (t * 100).rounded() / 100
            }
            clean.append(.init(tool: s.tool, color: s.color, size: round1(s.size), points: points, dash: s.dash, recordedAtOffset: cleanOffset))
        }
        guard d.texts.count <= maxTexts else { throw fail("A drawing holds up to 200 pasted texts") }
        let texts = try d.texts.map { t -> DrawingData.Text in
            guard isColor(t.color) else { throw fail("Unknown drawing text colour") }
            let length = t.text.unicodeScalars.count
            if let photo = t.photo {
                // A photo's box: no words, and a photo’s uid (PagePhotos.swift).
                guard length == 0, isPhotoID(photo), !t.card, !t.verseNumber else { throw fail("Not a drawing photo") }
                // Its crop, if any: a shape that keeps something (PhotoCrop.swift).
                if let crop = t.crop, !PhotoCrop.isValid(crop) { throw fail("Not a photo crop") }
            } else if t.crop != nil {
                throw fail("Not a photo crop")
            } else {
                guard (1...maxTextLength).contains(length), !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw fail("A pasted text needs 1–5,000 characters")
                }
            }
            guard [t.x, t.y, t.width, t.size, t.spacing, t.angle].allSatisfy(\.isFinite), xs.contains(t.x),
                  ys.contains(t.y), (leastTextWidth...Double(maxWidth)).contains(t.width),
                  textSizes.contains(t.size), textSpacings.contains(t.spacing), (-180...180).contains(t.angle),
                  [t.borderWidth, t.radius, t.padding].allSatisfy(\.isFinite), textBorders.contains(t.borderWidth),
                  textRadii.contains(t.radius), textPaddings.contains(t.padding),
                  t.height.map({ $0.isFinite && (0...Double(maxHeight)).contains($0) }) ?? true else {
                throw fail("A pasted text is out of range")
            }
            guard textFonts.contains(t.font), textAligns.contains(t.align), textLists.contains(t.list),
                  t.fill.map(isColor) ?? true, t.border.map(isColor) ?? true else {
                throw fail("Unknown drawing text style")
            }
            var clean = t
            clean.x = round1(t.x)
            clean.y = round1(t.y)
            clean.width = round1(t.width)
            clean.size = round1(t.size)
            clean.spacing = (t.spacing * 100).rounded() / 100
            clean.angle = round1(t.angle)
            clean.borderWidth = round1(t.borderWidth)
            clean.radius = round1(t.radius)
            clean.padding = round1(t.padding)
            clean.height = t.height.map(round1)
            return clean
        }
        guard d.shapes.count <= DrawingShapes.maxShapes, d.tapes.count <= DrawingTape.maxTapes else {
            throw fail("A drawing holds up to 500 shapes and 500 tapes")
        }
        let shapes = try d.shapes.map { zone ? try DrawingShapes.checkedZone($0) : try DrawingShapes.checked($0, width: d.width, height: d.height) }
        let tapes = try d.tapes.map { zone ? try DrawingTape.checkedZone($0) : try DrawingTape.checked($0, width: d.width, height: d.height) }
        return DrawingData(width: d.width, height: d.height, paper: d.paper, strokes: clean, texts: texts, shapes: shapes, tapes: tapes)
    }

    static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    /// A `PagePhoto`'s uid as a photo’s box names it: a lowercase UUID, as server/drawings.py checks.
    static func isPhotoID(_ s: String) -> Bool {
        s.count == 36 && UUID(uuidString: s) != nil && s == s.lowercased()
    }

    /// The page grows as you write near its foot (the paper below it looks the same), so nothing
    /// written there is squeezed onto the last line: the height to keep for writing that reaches `lowest`.
    static func room(below lowest: Double, height: Int) -> Int {
        guard lowest > Double(height) - 60 else { return height }
        return min(maxHeight, Int(((lowest + 200) / 100).rounded(.up)) * 100)
    }

    enum Side: String, CaseIterable { case top, bottom, left, right }

    /// Whether Add room has room to add on a side: up to the largest page. `continues`: the page is a
    /// leaf page with a continuation; room at its foot would open a blank band through any stroke
    /// that crosses the join, so there is none to add below (room above moves the writing and the
    /// join down together; writing or moving something onto its very foot still grows it).
    static func canAddRoom(_ side: Side, width: Int, height: Int, continues: Bool = false) -> Bool {
        switch side {
        case .top: height < maxHeight
        case .bottom: height < maxHeight && !continues
        case .left, .right: width < maxWidth
        }
    }

    /// `room(below:height:)` for a canvas that knows only its whole drawing's lowest ink after each
    /// change (the iPad's, the Mac's after a lasso move or a paste): room only when the lowest ink has
    /// moved down past `before`, the lowest the page's ink had been (nil: nothing was on the page).
    /// The lowest ink is an outline, a stroke's width included, and a full page's is already past its
    /// foot (a stroke ending at y 6000 is drawn to 6002): asked for at every change, a stroke at the
    /// top of such a page grew it by a step and saved a new size (lane tall-pages; the old 6000 clamp
    /// hid it).
    /// `own`: the lowest own coordinate (a stroke's point, not its outline) of the ink just changed,
    /// when the canvas has it. An outline is not a page's height: where a wide stroke's outline is
    /// already past the foot, a finer stroke can dip below the foot without passing that outline, and
    /// with no room it would be flattened onto the foot at the save (or the save refused, on a page
    /// that reads its points as they are). So ink with an own coordinate past the foot always gets
    /// room, moved down or not; a stroke that ends exactly on the foot (a full page's) has none.
    static func room(below lowest: Double, was before: Double?, own: Double? = nil, height: Int) -> Int {
        // As kept (to a tenth): 6000.04 is kept as 6000, on the foot; 6000.06 as 6000.1, past it.
        if let own, own.isFinite, round1(own) > Double(height) { return room(below: max(lowest, own), height: height) }
        guard lowest > (before ?? -.infinity) + 0.5 else { return height }
        return room(below: lowest, height: height)
    }

    /// Lane w1-ink: `room(below:was:own:height:)` after exactly one stroke was written, from that stroke alone: its
    /// outline's foot and its own lowest point (nil unless its outline reaches past the foot), and `before`, the
    /// lowest the page's ink had been. The same answer as the whole page's while the page had room for what was on
    /// it already (its ink's foot was `before`, none of its own points past its foot), so a stroke no longer reads
    /// every stroke on a full page: a stroke at the top of a full page doesn't grow it (lane tall-pages), and a
    /// fine stroke dipping below the foot under a wide one gets room.
    static func roomAfterAppend(strokeLowest: Double, strokeOwn: Double?, was before: Double, height: Int) -> Int {
        let lowest = max(before, strokeLowest)
        if let own = strokeOwn, own.isFinite, round1(own) > Double(height) { return room(below: max(lowest, own), height: height) }
        guard strokeLowest > before + 0.5 else { return height }
        return room(below: strokeLowest, height: height)
    }

    /// The foot of a page's strokes as they're drawn (each point, and half its stroke's size below
    /// it), or nil with no strokes.
    static func inkFoot(_ strokes: [DrawingData.Stroke]) -> Double? {
        strokes.compactMap { s in s.points.compactMap { $0.count > 1 ? $0[1] : nil }.max().map { $0 + s.size / 2 } }.max()
    }

    /// The height a page opens at in the iPad's box: with room under ink that reaches its last 60
    /// units, as the canvas's load gave it before lane tall-pages, where that is safe. A page with a
    /// continuation never grows by being opened (room at its foot would open a band through writing
    /// that crosses the join), and a page that never grew past the old limit stops at it (a full
    /// 6000 page, whose outline is past its foot already, opens as it is). A page he has grown past
    /// the old limit, with no continuation, gets its room up to the tallest page.
    static func roomAtOpen(inkFoot: Double?, height: Int, continues: Bool) -> Int {
        guard let inkFoot, !continues else { return height }
        let cap = height > oldMaxHeight ? maxHeight : oldMaxHeight
        return max(height, min(cap, room(below: inkFoot, height: height)))
    }

    /// More room on one side of a page, as far as the largest page allows: its new size, and how far
    /// the strokes move so that what's written stays put (room above or to the left comes before them).
    static func adding(_ amount: Int, on side: Side, width: Int, height: Int) -> (width: Int, height: Int, dx: Double, dy: Double) {
        switch side {
        case .top, .bottom:
            let grown = min(maxHeight, height + amount)
            return (width, grown, 0, side == .top ? Double(grown - height) : 0)
        case .left, .right:
            let grown = min(maxWidth, width + amount)
            return (grown, height, side == .left ? Double(grown - width) : 0, 0)
        }
    }

    /// Strokes moved across the page (when room is added above or to the left of them).
    static func shifted(_ strokes: [DrawingData.Stroke], dx: Double, dy: Double) -> [DrawingData.Stroke] {
        guard dx != 0 || dy != 0 else { return strokes }
        return strokes.map { s in
            var s = s
            s.points = s.points.map { [$0[0] + dx, $0[1] + dy, $0[2]] }
            return s
        }
    }

    /// Pasted texts moved with them.
    static func shifted(_ texts: [DrawingData.Text], dx: Double, dy: Double) -> [DrawingData.Text] {
        texts.map { t in
            var t = t
            t.x += dx
            t.y += dy
            return t
        }
    }

    /// Compact JSON with keys in the server's order, for storing.
    static func encode(_ d: DrawingData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(d)
    }

    static func decode(_ data: Data) throws -> DrawingData {
        try JSONDecoder().decode(DrawingData.self, from: data)
    }

    // MARK: References in note text

    static let referencePattern = try! NSRegularExpression(
        pattern: #"!\[([^\]\n]*)\]\(drawing:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\)"#)

    static func reference(_ id: String) -> String { "![Handwritten note](drawing:\(id))" }

    static func references(in body: String) -> [String] {
        let ns = body as NSString
        return referencePattern.matches(in: body, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 2)) }
    }

    enum Part: Equatable {
        case text(String)
        case drawing(String)
    }

    // Leaf links are presentation only. `references` above deliberately remains legacy Drawings
    // only, so replay, export and old note revisions never mistake a leaf for a missing file.
    static let leafPattern = try! NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\(leaf:(leaf/[0-9a-f]{64}|[0-9a-f-]{36})\)"#)
    static let hiddenLeafPattern = try! NSRegularExpression(pattern: "(?:\\n\\n)?" + leafPattern.pattern)
    static let picturePattern = try! NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\((?:drawing:|leaf:)([0-9a-f-]{36}|leaf/[0-9a-f]{64})\)"#)

    /// Note text split into words and drawings, in order.
    static func parts(of body: String) -> [Part] {
        let ns = body as NSString
        var parts: [Part] = []
        var last = 0
        for m in picturePattern.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > last { parts.append(.text(ns.substring(with: NSRange(location: last, length: m.range.location - last)))) }
            parts.append(.drawing(ns.substring(with: m.range(at: 2))))
            last = m.range.location + m.range.length
        }
        if last < ns.length { parts.append(.text(ns.substring(from: last))) }
        return parts
    }

    /// The words typed in a note, without its drawings' links, for searching: the link's markup
    /// ("![Handwritten note](drawing:…)") isn't words he wrote, and searching "handwritten",
    /// "note" or "drawing" found every note with a drawing (2026-10-06). The handwriting's own
    /// words and those pasted onto its pages are searched beside these (AppModel.allNotes).
    static func typedWords(of body: String) -> String {
        parts(of: body).map { if case .text(let t) = $0 { return t } else { return "\n" } }.joined()
    }

    /// Adds a drawing on its own line at the end of the note (as the web app does with no cursor).
    static func appending(_ id: String, to body: String) -> String {
        let trimmed = body.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        return (trimmed.isEmpty ? "" : trimmed + "\n\n") + reference(id) + "\n"
    }

    /// Note text for typing in: each drawing link shown as `[✎ drawing N]`, in order.
    static func placeholders(in body: String) -> String {
        var n = 0
        let ns = body as NSString
        var result = ""
        var last = 0
        for m in referencePattern.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            n += 1
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + "[✎ drawing \(n)]"
            last = m.range.location + m.range.length
        }
        let shown = result + ns.substring(from: last)
        return hiddenLeafPattern.stringByReplacingMatches(in: shown, range: NSRange(location: 0, length: shown.utf16Length), withTemplate: "")
    }

    /// The reverse: placeholders back to the drawings they stood for (`ids` in their original
    /// order). A placeholder that was deleted takes its drawing with it; one typed by hand for a
    /// drawing that isn't there stays as text.
    static func restoringPlaceholders(_ text: String, ids: [String]) -> String {
        let pattern = try! NSRegularExpression(pattern: #"\[✎ drawing (\d+)\]"#)
        let ns = text as NSString
        var result = ""
        var last = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let n = Int(ns.substring(with: m.range(at: 1))) ?? 0
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            result += (1...max(1, ids.count)).contains(n) && n <= ids.count ? reference(ids[n - 1]) : ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return result + ns.substring(from: last)
    }

    /// The note's words after the editor's text became `typed`, from `body` as it was: each
    /// whole placeholder goes back to its drawing, as `restoringPlaceholders` does, with two rules
    /// for the drawing box's typed words (iPad, 2026-10-12), a plain text box where a Backspace
    /// takes a placeholder one character at a time.
    ///
    /// - The drawing the box is open on (`open`) stays in the words while the box is open. A
    ///   Backspace into its placeholder, a selection across it or typing inside it is mended: the
    ///   placeholder stays whole and the rest of the edit is kept around it, typing inside it going
    ///   after it. Broken, it took the link out, so the typed words' saves in between (keyboard
    ///   hidden, the Pencil on the page) wrote revisions without the handwriting, and Cancel left
    ///   the note's current version without it.
    /// - A drawing is linked once. A second placeholder for a drawing the words already link (a
    ///   copied placeholder pasted, or "]" typed back onto a broken one beside the link Save put
    ///   back) is dropped, and the one that was there stays where it was. Kept as text it would
    ///   read as a placeholder and become a second link at the next keystroke (every keystroke
    ///   restores the whole text), and the same handwriting showed twice.
    ///
    /// Deleting the placeholder of any other drawing takes that drawing out, as before.
    static func editedBody(_ body: String, typed: String, keeping open: String? = nil) -> String {
        let shown = placeholders(in: body)
        guard typed != shown else { return body }
        let ids = references(in: body)
        let before = Array(shown.unicodeScalars)
        var text = Array(typed.unicodeScalars)
        var edit = TypedEdit(from: before, to: text)
        func drawing(_ t: Placeholder) -> String? { ids.indices.contains(t.number - 1) ? ids[t.number - 1] : nil }
        if let open, ids.contains(open), !placeholders(in: text).contains(where: { drawing($0) == open }),
           let broken = placeholders(in: before).first(where: { drawing($0) == open && edit.touches($0.range, after: false) }) {
            text = edit.keeping(broken.range, whole: before, typed: text)
            edit = TypedEdit(from: before, to: text)
        }
        // One placeholder per drawing: the first that was there before this edit, else the first.
        // One for a drawing the words don't name stays as text, as before.
        let found = placeholders(in: text).compactMap { t in drawing(t).map { (place: t, id: $0) } }
        var kept: [String: Int] = [:]
        for (i, f) in found.enumerated() where kept[f.id] == nil && !edit.touches(f.place.range, after: true) { kept[f.id] = i }
        for (i, f) in found.enumerated() where kept[f.id] == nil { kept[f.id] = i }
        var result = String.UnicodeScalarView()
        var last = 0
        for (i, f) in found.enumerated() {
            result.append(contentsOf: text[last..<f.place.range.lowerBound])
            if kept[f.id] == i { result.append(contentsOf: reference(f.id).unicodeScalars) }
            last = f.place.range.upperBound
        }
        result.append(contentsOf: text[last...])
        let leaves = leafPattern.matches(in: body, range: NSRange(location: 0, length: body.utf16Length)).map { (body as NSString).substring(with: $0.range) }
        return String(result) + (leaves.isEmpty ? "" : "\n\n" + leaves.joined(separator: "\n"))
    }

    /// A `[✎ drawing N]` in typed text, by Unicode scalar offsets (never inside a character made
    /// of two UTF-16 units, so splicing around it can't split one).
    struct Placeholder: Equatable {
        var range: Range<Int>
        var number: Int
    }

    static func placeholders(in text: [Unicode.Scalar]) -> [Placeholder] {
        let opening = Array("[✎ drawing ".unicodeScalars)
        var found: [Placeholder] = []
        var i = 0
        while i + opening.count < text.count {
            guard text[i..<(i + opening.count)].elementsEqual(opening) else { i += 1; continue }
            var end = i + opening.count
            while end < text.count, ("0"..."9").contains(text[end]) { end += 1 }
            if end > i + opening.count, end < text.count, text[end] == "]" {
                let digits = String(String.UnicodeScalarView(text[(i + opening.count)..<end]))
                found.append(Placeholder(range: i..<(end + 1), number: Int(digits) ?? 0))
                i = end + 1
            } else {
                i += 1
            }
        }
        return found
    }

    /// What one change in the editor did: the text from `start` to `oldEnd` became the text from
    /// `start` to `newEnd` (the longest run alike at each end is left out).
    struct TypedEdit {
        var start: Int
        var oldEnd: Int
        var newEnd: Int

        init(from old: [Unicode.Scalar], to new: [Unicode.Scalar]) {
            var p = 0
            while p < old.count, p < new.count, old[p] == new[p] { p += 1 }
            var s = 0
            while s < old.count - p, s < new.count - p, old[old.count - 1 - s] == new[new.count - 1 - s] { s += 1 }
            start = p
            oldEnd = old.count - s
            newEnd = new.count - s
        }

        /// Whether the change reaches into `range` of the text before it (`after` false) or after
        /// it: overlapping it, or put in (or joined) strictly inside it.
        func touches(_ range: Range<Int>, after: Bool) -> Bool {
            let end = after ? newEnd : oldEnd
            if start < end { return start < range.upperBound && end > range.lowerBound }
            return start > range.lowerBound && start < range.upperBound
        }

        /// The typed text with the placeholder at `range` of `old` kept whole: the change applied
        /// around it, what was typed going before it when the change began before it, else after it.
        func keeping(_ range: Range<Int>, whole old: [Unicode.Scalar], typed new: [Unicode.Scalar]) -> [Unicode.Scalar] {
            let added = new[start..<newEnd]
            var out: [Unicode.Scalar] = []
            if start < range.lowerBound {
                out += old[..<start]
                out += added
                out += old[min(oldEnd, range.lowerBound)..<range.lowerBound]
            } else {
                out += old[..<range.lowerBound]
            }
            out += old[range]
            if start >= range.lowerBound { out += added }
            out += old[max(oldEnd, range.upperBound)...]
            return out
        }
    }

    static func replacing(_ old: String, with new: String, in body: String) -> String {
        body.replacingOccurrences(of: "(drawing:\(old))", with: "(drawing:\(new))")
    }

    /// The note's words with a drawing just saved from the box: in the place of the drawing the box
    /// opened on, or on a line of its own at the end when that one isn't in the words any more (its
    /// `[✎ drawing N]` deleted in the box's typed words while the box was open). The replacing
    /// alone found nothing then, and the ink saved was left out of its note while the box said it
    /// was saved in it (2026-10-11).
    static func putting(_ id: String, replacing old: String?, in body: String) -> String {
        if let old, references(in: body).contains(old) { return replacing(old, with: id, in: body) }
        return appending(id, to: body)
    }

    static func removing(_ id: String, from body: String) -> String {
        let pattern = #"\n*!\[[^\]\n]*\]\(drawing:"# + id + #"\)\n*"#
        guard let range = body.range(of: pattern, options: .regularExpression) else { return body }
        let match = body[range]
        let joint = match.hasPrefix("\n") && match.hasSuffix("\n") ? "\n\n" : ""
        return body.replacingCharacters(in: range, with: joint).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Rendering (shared by both apps' pictures)

    /// How wide a stroke is at a pressure: the fountain pen follows it, the brush pen follows it
    /// far more (from a hairline to 1.7 times its size), the pencil a little; the highlighter keeps
    /// its width. server/drawings.py pen_width, src/drawing.ts penWidth.
    static func penWidth(tool: String, size: Double, pressure: Double) -> Double {
        switch tool {
        case "pen": size * (0.35 + 0.95 * pressure)
        case "brush": size * (0.08 + 1.62 * pressure)
        case "pencil": size * (0.75 + 0.5 * pressure)
        default: size
        }
    }

    struct Run: Equatable {
        var width: Double
        var points: [[Double]]
    }

    /// Runs of equal (quantised) width, as server/drawings.py stroke_runs; a single point is a dot.
    static func runs(_ s: DrawingData.Stroke) -> (dot: (x: Double, y: Double, r: Double)?, runs: [Run]) {
        // Strokes are checked on save and import; this keeps an unchecked one from trapping.
        let pts = s.points.filter { $0.count == 3 }
        if pts.isEmpty { return (nil, []) }
        if pts.count == 1 {
            return ((pts[0][0], pts[0][1], penWidth(tool: s.tool, size: s.size, pressure: pts[0][2]) / 2), [])
        }
        var runs: [Run] = []
        for i in 0..<(pts.count - 1) {
            var w = (penWidth(tool: s.tool, size: s.size, pressure: pts[i][2])
                     + penWidth(tool: s.tool, size: s.size, pressure: pts[i + 1][2])) / 2
            w = max(0.5, (w * 2).rounded(.toNearestOrEven) / 2)  // Python's round(): halves to even
            if let last = runs.last, last.width == w {
                runs[runs.count - 1].points.append(pts[i + 1])
            } else {
                runs.append(Run(width: w, points: [pts[i], pts[i + 1]]))
            }
        }
        return (nil, runs)
    }

    /// The precise eraser: what is left of a stroke after erasing a circle of `radius` at a point,
    /// as the pieces either side of each gap (none if it was all erased, the stroke itself if the
    /// circle missed it). Long segments are filled in first, so a quick line can be cut too.
    static func erasing(_ s: DrawingData.Stroke, x: Double, y: Double, radius: Double) -> [DrawingData.Stroke] {
        // A dashed or dotted line keeps its dashes where they were (DrawingStyles.swift).
        if s.dash != nil, s.points.count >= 2 { return erasingDashed(s, x: x, y: y, radius: radius) }
        guard touches(s, x: x, y: y, radius: radius) else { return [s] }
        let r = radius + s.size / 2
        let step = max(1, r / 2)
        var points: [[Double]] = []
        for p in s.points where p.count == 3 {
            if let last = points.last {
                let gap = hypot(p[0] - last[0], p[1] - last[1])
                let extra = Int(gap / step)
                if extra > 0, points.count + extra < 5000 {
                    for i in 1...extra {
                        let t = Double(i) / Double(extra + 1)
                        points.append([round1(last[0] + (p[0] - last[0]) * t), round1(last[1] + (p[1] - last[1]) * t),
                                       ((last[2] + (p[2] - last[2]) * t) * 100).rounded() / 100])
                    }
                }
            }
            points.append(p)
        }
        var pieces: [[[Double]]] = [[]]
        for p in points {
            if hypot(p[0] - x, p[1] - y) <= r {
                if !pieces[pieces.count - 1].isEmpty { pieces.append([]) }
            } else {
                pieces[pieces.count - 1].append(p)
            }
        }
        // A lone point left at a cut would be a dot that wasn't drawn; a stroke that was a dot stays one.
        let least = s.points.count == 1 ? 1 : 2
        // Each piece keeps the stroke's tool, colour, size and line style.
        return pieces.filter { $0.count >= least }.map { var piece = s; piece.points = $0; return piece }
    }

    /// The stroke eraser removes whole strokes that pass within `radius` of a point.
    static func touches(_ s: DrawingData.Stroke, x: Double, y: Double, radius: Double) -> Bool {
        let r = radius + s.size / 2
        let p = s.points.filter { $0.count == 3 }
        if p.isEmpty { return false }
        if p.count == 1 { return hypot(p[0][0] - x, p[0][1] - y) <= r }
        for i in 0..<(p.count - 1) {
            let (ax, ay, bx, by) = (p[i][0], p[i][1], p[i + 1][0], p[i + 1][1])
            let dx = bx - ax, dy = by - ay
            let length = dx * dx + dy * dy
            let t = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / (length == 0 ? 1 : length)))
            if hypot(ax + t * dx - x, ay + t * dy - y) <= r { return true }
        }
        return false
    }
}

private extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(high, Swift.max(low, self)) }
}
