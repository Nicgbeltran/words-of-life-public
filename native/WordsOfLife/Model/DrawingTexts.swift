import CoreGraphics
import CoreText
import Foundation

/// Text boxes on a handwritten page (DrawingData.Text), as GoodNotes has them (2026-10-06): pasted
/// (a verse copied from the chapter comes with its reference, so the note links to that verse once
/// the drawing is in it, NoteMentions) or typed with the Text tool, then moved, resized, turned and
/// formatted (TextBoxes for the handles, the drawing box's Object Menu for the rest).
///
/// Laid out the same way everywhere, so a text wraps where it did when it was made: its font at its
/// size, lines `spacing` sizes apart, the first baseline 0.9 sizes down (at the usual spacing),
/// broken greedily between words to the box's width (a word too long for the box between its
/// letters), each "\n" starting a new paragraph; a list indents every paragraph behind its bullet or
/// number. server/drawings.py breaks lines the same way, with the fonts' widths in a table
/// (server/text_widths.py, from scripts/text_widths.swift).
enum DrawingTexts {
    /// The size a new text starts at: GoodNotes' Modern 24 (measured in Goodnotes 7.1, 2026-10-06).
    static let defaultSize = 40.0
    static let defaultSpacing = 1.25
    /// GoodNotes gives sizes in points of a page about 600 points wide; ours is 1000 units, so the
    /// menus show units × 0.6, and 40 units reads 24 as there.
    static let pointScale = 0.6

    struct Line: Equatable {
        var text: String
        /// Its baseline, down from the text's top, in units.
        var baseline: Double
        /// Where it starts, from the text's left edge (alignment and a list's indent).
        var x: Double
        /// Its width as measured (words and single spaces).
        var width: Double
        /// Extra room after each space, when justified.
        var gap: Double = 0
        /// A list's bullet or number, on a paragraph's first line.
        var marker: String?
        /// Which paragraph of the text it's in (a verse's reference is its box's last, VerseBoxLook).
        var paragraph = 0
    }

    // MARK: Fonts

    /// GoodNotes' three: Modern (Helvetica Neue), Classic (Palatino) and Technical (Menlo).
    static let fontTitles: [(key: String, title: String)] = [("modern", "Modern"), ("classic", "Classic"), ("technical", "Technical")]

    static func fontName(_ t: DrawingData.Text) -> String {
        let family = switch t.font { case "modern": "HelveticaNeue"; case "technical": "Menlo"; default: "Palatino" }
        switch (t.bold, t.italic) {
        case (false, false): return family == "Palatino" ? "Palatino-Roman" : family == "Menlo" ? "Menlo-Regular" : family
        case (true, false): return family + "-Bold"
        case (false, true): return family + "-Italic"
        case (true, true): return family + "-BoldItalic"
        }
    }

    static func font(_ t: DrawingData.Text) -> CTFont { CTFontCreateWithName(fontName(t) as CFString, CGFloat(t.size), nil) }

    static func width(_ s: String, _ font: CTFont) -> Double {
        guard !s.isEmpty else { return 0 }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): font]))
        return Double(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    // MARK: Layout

    static func lineHeight(_ t: DrawingData.Text) -> Double { t.spacing * t.size }
    static func baseline(_ t: DrawingData.Text) -> Double { (0.9 + (t.spacing - defaultSpacing) / 2) * t.size }
    /// How far a list's paragraphs sit in from the box's left edge, behind their markers; a verse's
    /// words a little further, behind its number (`verseNumber`).
    static func indent(_ t: DrawingData.Text) -> Double { t.verseNumber ? 1.6 * t.size : t.list.isEmpty ? 0 : 1.3 * t.size }

    /// A verse's number, as a verse put on the page starts its words with (PagePassage): one to three digits.
    static func isVerseNumber(_ word: String) -> Bool { (1...3).contains(word.count) && word.allSatisfy { ("0"..."9").contains($0) } }

    private static let cache = NSCache<NSString, LinesBox>()
    private final class LinesBox { let lines: [Line]; init(_ l: [Line]) { lines = l } }

    /// The text's lines, in the page's units (worked out once for each text and kept).
    static func lines(_ t: DrawingData.Text) -> [Line] {
        let key = "\(t.font)|\(t.bold)|\(t.italic)|\(t.size)|\(t.width)|\(t.spacing)|\(t.align)|\(t.list)|\(t.verseNumber)|\(t.text)" as NSString
        if let known = cache.object(forKey: key) { return known.lines }
        let laid = layout(t)
        cache.setObject(LinesBox(laid), forKey: key)
        return laid
    }

    private static func layout(_ t: DrawingData.Text) -> [Line] {
        let font = font(t)
        let space = width(" ", font)
        let indent = indent(t)
        let room = max(1, t.width - indent)
        var out: [Line] = []
        var number = 0
        for (index, paragraph) in t.text.components(separatedBy: "\n").enumerated() {
            var lines: [(text: String, width: Double, words: Int)] = []
            var line = ""
            var lineWidth = 0.0
            var words = 0
            var all = paragraph.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            // A verse's number hangs beside its words: the first paragraph's first word, when it's one.
            var verse: String?
            if t.verseNumber, index == 0, let first = all.first, isVerseNumber(first) { verse = all.removeFirst() }
            for word in all {
                var w = width(word, font)
                if !line.isEmpty, lineWidth + space + w <= room {
                    line += " " + word
                    lineWidth += space + w
                    words += 1
                    continue
                }
                if !line.isEmpty { lines.append((line, lineWidth, words)) }
                var rest = word
                // A word wider than the box goes on in pieces as wide as it allows.
                while w > room, rest.count > 1 {
                    var piece = ""
                    for c in rest {
                        if !piece.isEmpty, width(piece + String(c), font) > room { break }
                        piece.append(c)
                    }
                    lines.append((piece, width(piece, font), 1))
                    rest = String(rest.dropFirst(piece.count))
                    w = width(rest, font)
                }
                line = rest
                lineWidth = w
                words = 1
            }
            lines.append((line, lineWidth, words))
            let empty = paragraph.trimmingCharacters(in: .whitespaces).isEmpty
            if !empty { number += 1 }
            for (i, l) in lines.enumerated() {
                var x = indent
                var gap = 0.0
                switch t.align {
                case "center": x += (room - l.width) / 2
                case "right": x += room - l.width
                case "justify":
                    // Every line but a paragraph's last fills the width, the room shared between its spaces.
                    if i < lines.count - 1, l.words > 1 { gap = max(0, room - l.width) / Double(l.words - 1) }
                default: break
                }
                let listed: String? = t.verseNumber ? nil : t.list == "bullet" ? "•" : t.list == "number" ? "\(number)." : nil
                let marker: String? = i == 0 && !empty ? (verse ?? listed) : nil
                out.append(Line(text: l.text, baseline: 0, x: x, width: l.width, gap: gap, marker: marker, paragraph: index))
            }
        }
        let first = baseline(t), step = lineHeight(t)
        for i in out.indices { out[i].baseline = first + Double(i) * step }
        return out
    }

    // MARK: Geometry

    /// The words' box, unturned: as wide as the text, as tall as its lines (or its least height).
    static func frame(_ t: DrawingData.Text) -> CGRect {
        if t.card, let card = VerseCards.frame(t) { return card }  // a verse card's label and words (VerseCards.swift)
        // A photo's box is as tall as it was made (its shape), with no words to measure.
        if t.isPhoto { return CGRect(x: t.x, y: t.y, width: t.width, height: max(1, t.height ?? t.width)) }
        let words = Double(lines(t).count) * lineHeight(t)
        return CGRect(x: t.x, y: t.y, width: t.width, height: max(words, t.height ?? 0))
    }

    /// Room round the words, inside the box's edge (Textbox Style's Padding).
    static func padding(_ t: DrawingData.Text) -> Double { t.padding }

    /// How wide the words want to be on one line each paragraph (the Text tool's box grows to this
    /// as it's typed in, up to its room).
    static func naturalWidth(_ t: DrawingData.Text) -> Double {
        let font = font(t)
        return indent(t) + (t.text.components(separatedBy: "\n").map { width($0, font) }.max() ?? 0)
    }

    /// The box as drawn and chosen, unturned: the words' box and its padding.
    static func box(_ t: DrawingData.Text) -> CGRect {
        let p = padding(t)
        return frame(t).insetBy(dx: -p, dy: -p)
    }

    static func center(_ t: DrawingData.Text) -> CGPoint {
        let f = frame(t)
        return CGPoint(x: f.midX, y: f.midY)
    }

    /// Turns page points about the text's centre by its angle (or back, `inverse`).
    static func turning(_ t: DrawingData.Text, inverse: Bool = false) -> CGAffineTransform {
        guard t.angle != 0 else { return .identity }
        let c = center(t), a = (inverse ? -t.angle : t.angle) * .pi / 180
        return CGAffineTransform(translationX: c.x, y: c.y).rotated(by: a).translatedBy(x: -c.x, y: -c.y)
    }

    /// The box's four corners on the page, turned: top left first, clockwise.
    static func corners(_ t: DrawingData.Text) -> [CGPoint] {
        let b = box(t), turn = turning(t)
        return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
            .map { $0.applying(turn) }
    }

    /// The upright rectangle the turned box fills on the page (for the lasso's box and page growth).
    static func bounds(_ t: DrawingData.Text) -> CGRect {
        guard t.angle != 0 else { return box(t) }
        let c = corners(t)
        let xs = c.map(\.x), ys = c.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Whether a page point is on the box (`slop` units round it), turned as the box is.
    static func contains(_ t: DrawingData.Text, _ p: CGPoint, slop: Double = 0) -> Bool {
        box(t).insetBy(dx: -slop, dy: -slop).contains(p.applying(turning(t, inverse: true)))
    }

    /// Points spread over a text's box, for the lasso to test (most of them inside takes it).
    static func samples(_ t: DrawingData.Text) -> [DrawingSelection.V] {
        let b = box(t), turn = turning(t)
        return [0.1, 0.5, 0.9].flatMap { fx in
            [0.1, 0.5, 0.9].map { fy in
                let p = CGPoint(x: b.minX + b.width * fx, y: b.minY + b.height * fy).applying(turn)
                return DrawingSelection.V(p.x, p.y)
            }
        }
    }

    // MARK: Drawing

    /// Draws a text into a context whose y runs downwards (UIKit's, or SwiftUI's) and whose units are
    /// the page's (the caller scales and moves it): its Textbox Style, then its words (unless `words`
    /// is false, while they're being typed over it).
    static func draw(_ t: DrawingData.Text, in cg: CGContext, dark: Bool, words: Bool = true) {
        if t.card, let quote = VerseCards.quote(t) { return VerseCards.draw(t, quote: quote, in: cg, dark: dark, words: words) }
        cg.saveGState()
        cg.concatenate(turning(t))
        let b = box(t)
        // A passage's verse box: on a verse card's paper, its number and reference in the card's
        // label brown (VerseBoxLook, PagePassage.swift); its words, lines and box as they are.
        let verseBox = VerseBoxLook.isVerseBox(t)
        // One from before the look has no corners or outline of its own: the look's.
        let old = verseBox && !VerseBoxLook.hasLook(t)
        let radius = max(0, min(old ? VerseBoxLook.radius : t.radius, b.height / 2, b.width / 2))
        let shape = CGPath(roundedRect: b, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if verseBox {
            cg.addPath(shape)
            cg.setFillColor(cgColor(dark ? VerseCards.paper.dark : VerseCards.paper.light))
            cg.fillPath()
            cg.addPath(shape)
            cg.setStrokeColor(cgColor(dark ? VerseCards.edge.dark : VerseCards.edge.light))
            cg.setLineWidth(old ? VerseBoxLook.borderWidth : t.borderWidth)
            cg.strokePath()
        } else if let photo = t.photo {
            // A photo (PagePhotos.swift): its frame’s fill and shadow behind it, the photo, then
            // the outline over its edge.
            var frameOnly = t
            frameOnly.border = nil
            plainStyle(frameOnly, shape: shape, box: b, radius: radius, in: cg, dark: dark)
            PagePhotos.draw(photo, in: b.insetBy(dx: t.padding, dy: t.padding), radius: max(0, radius - t.padding), crop: t.crop, cg: cg, dark: dark)
            if t.border != nil, t.borderWidth > 0 {
                var outline = t
                outline.fill = nil
                outline.shadow = false
                plainStyle(outline, shape: shape, box: b, radius: radius, in: cg, dark: dark)
            }
            return cg.restoreGState()
        } else {
            plainStyle(t, shape: shape, box: b, radius: radius, in: cg, dark: dark)
        }
        guard words else { return cg.restoreGState() }
        drawWords(t, label: verseBox ? cgColor(dark ? VerseCards.labelInk.dark : VerseCards.labelInk.light) : nil, in: cg, dark: dark)
        cg.restoreGState()
    }

    /// A box's own Textbox Style: its shadow, fill and outline.
    private static func plainStyle(_ t: DrawingData.Text, shape: CGPath, box b: CGRect, radius: Double, in cg: CGContext, dark: Bool) {
        if t.shadow {
            // A soft shadow below: a few faint rounded boxes, the same on every platform and zoom.
            for k in 1...3 {
                let drop = 0.06 * t.size * Double(k)
                cg.addPath(CGPath(roundedRect: b.offsetBy(dx: 0, dy: drop).insetBy(dx: -drop / 3, dy: 0), cornerWidth: radius,
                                  cornerHeight: radius, transform: nil))
                cg.setFillColor(gray: 0, alpha: dark ? 0.16 : 0.07)
                cg.fillPath()
            }
            if t.fill == nil {
                cg.addPath(shape)
                cg.setFillColor(cgColor(dark ? DrawingFormat.nativePaper.dark.fill : DrawingFormat.nativePaper.light.fill))
                cg.fillPath()
            }
        }
        if let fill = t.fill {
            cg.addPath(shape)
            cg.setFillColor(boxShade(fill, dark: dark))
            cg.fillPath()
        }
        if let border = t.border, t.borderWidth > 0 {
            cg.addPath(shape)
            cg.setStrokeColor(boxShade(border, dark: dark))
            cg.setLineWidth(t.borderWidth)
            cg.strokePath()
        }
    }

    /// The words, a verse's number in the bold of the box's font. `label`: a verse box's colour for
    /// its number and the passage's reference, which is set in the card label's face, a little smaller.
    private static func drawWords(_ t: DrawingData.Text, label: CGColor?, in cg: CGContext, dark: Bool) {
        let ink = shade(t.color, dark: dark)
        let font = font(t)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let reference = label == nil ? nil : VerseBoxLook.referenceParagraph(t)
        let referenceAttributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): VerseBoxLook.referenceFont(t),
            .init(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        func show(_ s: String, at x: Double, _ baseline: Double, as shown: [NSAttributedString.Key: Any]? = nil) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: shown ?? attributes))
            cg.saveGState()
            // CoreText draws upwards: flip about the baseline.
            cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            cg.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(line, cg)
            cg.restoreGState()
        }
        cg.setFillColor(ink)
        let space = width(" ", font)
        let markerFont = t.verseNumber && !t.bold ? Self.font({ var b = t; b.bold = true; return b }()) : font
        let markerAttributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): markerFont,
            .init(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        for line in lines(t) {
            let base = t.y + line.baseline
            if let marker = line.marker {
                let w = width(marker, markerFont)
                let mark = CTLineCreateWithAttributedString(NSAttributedString(string: marker, attributes: markerAttributes))
                cg.saveGState()
                if let label { cg.setFillColor(label) }
                cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                cg.textPosition = CGPoint(x: t.x + indent(t) - w - 0.35 * t.size, y: base)
                CTLineDraw(mark, cg)
                cg.restoreGState()
            }
            guard !line.text.isEmpty else { continue }
            var drawn = line.width
            if line.paragraph == reference, let label {
                cg.saveGState()
                cg.setFillColor(label)
                show(line.text, at: t.x + line.x, base, as: referenceAttributes)
                cg.restoreGState()
                continue
            }
            if line.gap > 0 {
                var x = t.x + line.x
                for word in line.text.split(separator: " ").map(String.init) {
                    show(word, at: x, base)
                    x += width(word, font) + space + line.gap
                }
                drawn = x - space - line.gap - (t.x + line.x)
            } else {
                show(line.text, at: t.x + line.x, base)
            }
            let thick = max(0.6, 0.06 * t.size)
            if t.underline { cg.fill(CGRect(x: t.x + line.x, y: base + 0.12 * t.size, width: drawn, height: thick)) }
            if t.strike { cg.fill(CGRect(x: t.x + line.x, y: base - 0.3 * t.size, width: drawn, height: thick)) }
        }
    }

    /// A Textbox Style colour as it shows: a verse card's paper and edge (a verse box's, or a style
    /// copied from one by Save as Default, or one with a shadow added) take the card's own shades on
    /// dark paper, where `shade` would keep the cream light under lightened words (Codex, lane
    /// sermon-verse-cards round 1); any other colour as `shade` gives it.
    static func boxShade(_ color: String, dark: Bool) -> CGColor {
        guard dark else { return shade(color, dark: false) }
        if color == VerseCards.paper.light { return cgColor(VerseCards.paper.dark) }
        if color == VerseCards.edge.light { return cgColor(VerseCards.edge.dark) }
        return shade(color, dark: true)
    }

    /// A colour of the format, as it shows on light or dark paper.
    static func shade(_ color: String, dark: Bool) -> CGColor {
        let shades = DrawingFormat.shades(color)
        return cgColor(dark ? shades.dark : shades.light)
    }

    /// A "#rrggbb" colour for CoreGraphics.
    static func cgColor(_ hex: String) -> CGColor {
        let v = UInt64(hex.dropFirst(), radix: 16) ?? 0
        return CGColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    // MARK: Making and changing

    /// What was pasted, ready for the page: line endings made "\n", tabs as spaces, blank lines at
    /// either end left off, and no more than a text holds.
    static func cleaned(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\t", with: " ")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.unicodeScalars.count > DrawingFormat.maxTextLength {
            s = String(String.UnicodeScalarView(s.unicodeScalars.prefix(DrawingFormat.maxTextLength)))
        }
        return s
    }

    /// A new text pasted onto a page `pageWidth` units wide, as GoodNotes places it (measured in
    /// Goodnotes 7.1, 2026-10-06): the box's top left at `at` when given (where the page was pressed),
    /// its words inside its padding, and as wide as the page allows from there to its right edge,
    /// wrapping at it; with no point (the toolbar's Paste, ⌘V), the same from the left margin, under
    /// what's written if that shows in `visible`, else near the top of what shows. It takes the Text
    /// tool's style (Save as Default).
    static func placed(_ text: String, at: CGPoint?, visible: CGRect, pageWidth: Double, lowest: Double?,
                       style: TextStyle = TextStyle()) -> DrawingData.Text {
        var t = DrawingData.Text(x: 0, y: 0, width: 0, size: style.size, color: style.color, text: text)
        style.apply(to: &t)
        let pad = t.padding
        var left: Double, top: Double
        if let at {
            left = at.x
            top = at.y
        } else {
            left = max(0, visible.minX) + 24
            let under = (lowest ?? -1) + 24
            top = lowest != nil && under >= visible.minY && under <= visible.maxY - 60 ? under : max(0, visible.minY) + 40
        }
        left = min(max(0, left), max(0, pageWidth - DrawingFormat.leastTextWidth - 2 * pad))
        t.width = DrawingFormat.round1(max(DrawingFormat.leastTextWidth, pageWidth - left - 2 * pad))
        t.x = DrawingFormat.round1(left + pad)
        t.y = DrawingFormat.round1(max(0, top) + pad)
        return t
    }

    /// Words added at the end of a page (a verse from Add to note, Claude's `addToPage`), as a note's
    /// words go at its end: under everything on the page, from the left margin, in `style`.
    static func added(_ text: String, to d: DrawingData, style: TextStyle) -> DrawingData.Text {
        placed(text, at: nil, visible: CGRect(x: 0, y: 0, width: Double(d.width), height: Double(DrawingFormat.maxHeight)),
               pageWidth: Double(d.width), lowest: lowest(d), style: style)
    }

    /// How far down anything on the page reaches (ink, texts, shapes, tape), or nil on a blank page.
    static func lowest(_ d: DrawingData) -> Double? {
        (d.strokes.flatMap { s in s.points.map { $0[1] + s.size / 2 } } + d.texts.map { Double(bounds($0).maxY) }
         + d.shapes.map { Double(DrawingShapes.bounds($0).maxY) } + d.tapes.map { Double(DrawingTape.bounds($0).maxY) }).max()
    }

    /// A text after the lasso's change: its centre moved, its size, width and least height scaled
    /// with a resize, its angle turned with a turn; kept on the page.
    static func applying(_ transform: CGAffineTransform, to t: DrawingData.Text, width: Double, height: Double) -> DrawingData.Text {
        let scale = Double(abs(transform.a * transform.d - transform.b * transform.c)).squareRoot()
        let turn = atan2(Double(transform.b), Double(transform.a)) * 180 / .pi
        var out = t
        out.size = DrawingFormat.round1(min(DrawingFormat.textSizes.upperBound, max(DrawingFormat.textSizes.lowerBound, t.size * scale)))
        out.width = DrawingFormat.round1(min(width, max(DrawingFormat.leastTextWidth, t.width * scale)))
        out.height = t.height.map { DrawingFormat.round1($0 * scale) }
        out.angle = normalized(t.angle + turn)
        let c = center(t).applying(transform)
        return placing(out, center: c, width: width, height: height)
    }

    /// The text with its centre at `c`, its corner kept on the page.
    static func placing(_ t: DrawingData.Text, center c: CGPoint, width: Double, height: Double) -> DrawingData.Text {
        var out = t
        let f = frame(t)
        out.x = DrawingFormat.round1(min(max(0, width - DrawingFormat.leastTextWidth), max(0, c.x - f.width / 2)))
        out.y = DrawingFormat.round1(min(height, max(0, c.y - f.height / 2)))
        return out
    }

    /// An angle as -180–180 degrees, to a tenth.
    static func normalized(_ angle: Double) -> Double {
        var a = angle.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 } else if a <= -180 { a += 360 }
        return DrawingFormat.round1(a)
    }

    /// All the words pasted into a drawing, for finding the passages they name.
    static func words(_ d: DrawingData) -> String {
        d.texts.filter { !$0.isPhoto }.map(\.text).joined(separator: "\n\n")
    }
}

/// How a text box looks, apart from its words and place: what the Text tool gives a new box, what
/// Save as Default keeps (`TextStyle.saved`), and what the Object Menu changes.
struct TextStyle: Codable, Equatable {
    var color = "ink"
    var size = DrawingTexts.defaultSize
    var font = "modern"
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var align = "left"
    /// New boxes start at GoodNotes' Automatic line height.
    var spacing = TextStyle.automaticSpacing
    var list = ""
    var fill: String?
    var border: String?
    var borderWidth = 0.0
    var radius = 0.0
    var padding = 16.0
    var shadow = false

    init() {}

    init(_ t: DrawingData.Text) {
        color = t.color; size = t.size; font = t.font; bold = t.bold; italic = t.italic; underline = t.underline; strike = t.strike
        align = t.align; spacing = t.spacing; list = t.list; fill = t.fill; border = t.border; shadow = t.shadow
        borderWidth = t.borderWidth; radius = t.radius; padding = t.padding
        // A verse from before the verse box look is drawn with it: the Object Menu shows that, and a
        // change there stores it (None then gives a plain verse in ink, no longer the old look).
        if VerseBoxLook.isVerseBox(t), !VerseBoxLook.hasLook(t) { VerseBoxLook.apply(to: &self) }
    }

    func apply(to t: inout DrawingData.Text) {
        t.color = color; t.size = size; t.font = font; t.bold = bold; t.italic = italic; t.underline = underline; t.strike = strike
        t.align = align; t.spacing = spacing; t.list = list; t.fill = fill; t.border = border; t.shadow = shadow
        t.borderWidth = borderWidth; t.radius = radius; t.padding = padding
    }

    /// A style kept by an older build (before the box's padding, corners and border width) reads with their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "ink"
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? DrawingTexts.defaultSize
        font = try c.decodeIfPresent(String.self, forKey: .font) ?? "modern"
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        strike = try c.decodeIfPresent(Bool.self, forKey: .strike) ?? false
        align = try c.decodeIfPresent(String.self, forKey: .align) ?? "left"
        spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? TextStyle.automaticSpacing
        list = try c.decodeIfPresent(String.self, forKey: .list) ?? ""
        fill = try c.decodeIfPresent(String.self, forKey: .fill)
        border = try c.decodeIfPresent(String.self, forKey: .border)
        borderWidth = try c.decodeIfPresent(Double.self, forKey: .borderWidth) ?? 0
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? 16
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? false
    }

    /// GoodNotes' Textbox Style presets, in its order (measured in Goodnotes 7.1, 2026-10-06): none,
    /// dark slate, lime, peach, white with a shadow; red, yellow, pale blue, navy, white with a border.
    struct Preset: Equatable {
        var name: String
        var fill: String?
        var border: String? = nil
        var borderWidth = 0.0
        var shadow = false
        /// Words in white on the dark ones.
        var light = false
    }

    static let presets: [Preset] = [
        Preset(name: "None", fill: nil), Preset(name: "Slate", fill: "#334155", light: true), Preset(name: "Lime", fill: "#d9f99d"),
        Preset(name: "Peach", fill: "#fed7aa"), Preset(name: "White with shadow", fill: "#ffffff", shadow: true),
        Preset(name: "Red", fill: "#fecaca"), Preset(name: "Yellow", fill: "#fef08a"), Preset(name: "Pale blue", fill: "#bfdbfe"),
        Preset(name: "Navy", fill: "#1e3a8a", light: true), Preset(name: "White with border", fill: "#ffffff", border: "#9ca3af", borderWidth: 2),
    ]

    mutating func apply(_ preset: Preset) {
        fill = preset.fill
        border = preset.border
        borderWidth = preset.borderWidth
        shadow = preset.shadow
        radius = preset.fill == nil ? 0 : 12
        if preset.light { color = "#ffffff" } else if color == "#ffffff" { color = "ink" }
    }

    static let defaultsKey = "drawingTextDefault"

    /// The style saved with Save as Default (GoodNotes' T with a heart), or the app's own.
    static func saved(_ defaults: UserDefaults = .standard) -> TextStyle {
        guard let data = defaults.data(forKey: defaultsKey), let style = try? JSONDecoder().decode(TextStyle.self, from: data),
              style.isValid else { return TextStyle() }
        return style
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    var isValid: Bool {
        DrawingFormat.isColor(color) && DrawingFormat.textSizes.contains(size) && DrawingFormat.textFonts.contains(font)
            && DrawingFormat.textAligns.contains(align) && DrawingFormat.textSpacings.contains(spacing) && DrawingFormat.textLists.contains(list)
            && (fill.map(DrawingFormat.isColor) ?? true) && (border.map(DrawingFormat.isColor) ?? true)
            && DrawingFormat.textBorders.contains(borderWidth) && DrawingFormat.textRadii.contains(radius) && DrawingFormat.textPaddings.contains(padding)
    }

    /// A size as GoodNotes shows it (points), and back.
    static func points(_ units: Double) -> Double { (units * DrawingTexts.pointScale * 2).rounded() / 2 }
    static func units(_ points: Double) -> Double { DrawingFormat.round1(points / DrawingTexts.pointScale) }

    /// GoodNotes' size slider, in points.
    static let pointRange = 6.0...72.0
    /// GoodNotes' Automatic line height: 28 points for 24-point text.
    static let automaticSpacing = 1.17
    /// GoodNotes' text colours (Change Color › Presets): eight bright, eight dark, then white, the
    /// greys and black.
    static let textColors = [
        "#ef4444", "#f97316", "#eab308", "#22c55e", "#38bdf8", "#3b82f6", "#a78bfa", "#f472b6",
        "#991b1b", "#92400e", "#a16207", "#166534", "#115e59", "#1e3a8a", "#6b21a8", "#86198f",
        "#ffffff", "#d1d5db", "#9ca3af", "#4b5563", "#000000",
    ]

    /// How a verse added to a handwritten note looks on its page (the author, 2026-10-11: "black size
    /// 14 font … as a box I can then move"): black at 14 points, in the Text tool's font, a plain
    /// box. Black stays black on white paper and is lightened on dark paper, as any colour is.
    static let versePoints = 14.0
    static func verse(font: String = TextStyle.saved().font) -> TextStyle {
        var style = TextStyle()
        style.font = DrawingFormat.textFonts.contains(font) ? font : style.font
        style.color = "#000000"
        style.size = units(versePoints)
        return style
    }
}
