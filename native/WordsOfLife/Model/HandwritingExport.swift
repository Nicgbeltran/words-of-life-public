import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Handwriting saved or shared as a file (the author, 2026-10-07: "export your handwritten notes on
/// mac and ipad and choose a specific format like 8.5 x 11 or just as a high quality pdf/image
/// that people can zoom in on their own to read"). One page of handwriting or many (a note's
/// drawings, a sermon's pages) goes out as:
///
/// - **Letter or A4 pages**, a PDF to print: each page of handwriting fills the paper's width and
///   runs on to as many sheets as it needs, cut in the space between two lines of writing rather
///   than through one; or, asked for, shrunk to fit one sheet. Portrait or landscape.
/// - **One PDF page** per page of handwriting, at its own size, to read on a screen: drawn as lines
///   (vector), so it stays sharp however far it's zoomed.
/// - **A picture** (PNG), all the pages one under another, at two or four pixels a unit (a usual
///   page 2000 or 4000 pixels wide), within what a phone can open.
///
/// Always on white paper (dim paper is for a dark room, not for others), with the page's lines or
/// grid unless left out, the empty paper round the writing trimmed unless the whole page is asked
/// for, and a heading (the note's or sermon's name and day, and page numbers) unless left out.
/// The sheets are drawn with Core Graphics (`draw`: the ink with the strokes' own drawing, StrokeArt,
/// as the app shows it), into the PDF as lines and text, not a picture of them, and on a worker, so
/// a long sermon's pages never hold taps and the Pencil (`make`). The preview draws the same.
enum HandwritingExport {
    enum Format: String, CaseIterable, Identifiable, Codable {
        case letter, a4, onePage, picture
        var id: String { rawValue }

        var title: String {
            switch self {
            case .letter: "Letter pages (8.5 × 11 in)"
            case .a4: "A4 pages"
            case .onePage: "One PDF page to zoom"
            case .picture: "Picture (PNG)"
            }
        }

        var short: String {
            switch self {
            case .letter: "Letter"
            case .a4: "A4"
            case .onePage: "Zoomable PDF"
            case .picture: "Picture"
            }
        }

        var detail: String {
            switch self {
            case .letter: "A PDF on US Letter paper, to print or send. A long page runs on to more sheets."
            case .a4: "A PDF on A4 paper, to print or send. A long page runs on to more sheets."
            case .onePage: "A PDF with each page of handwriting whole, at its own size. Drawn as lines, so it stays sharp however far anyone zooms in."
            case .picture: "A PNG picture of the handwriting, for messages and anywhere a PDF won’t go. Several pages go one under another."
            }
        }

        /// The paper, in points (72 an inch), upright.
        var paper: CGSize? {
            switch self {
            case .letter: CGSize(width: 612, height: 792)
            case .a4: CGSize(width: 595.28, height: 841.89)
            case .onePage, .picture: nil
            }
        }

        var isPaged: Bool { paper != nil }
        var isPDF: Bool { self != .picture }
        var contentType: UTType { isPDF ? .pdf : .png }
        var fileExtension: String { isPDF ? "pdf" : "png" }
    }

    /// On paper: fill the paper's width (a long page runs on to more sheets), or each page of
    /// handwriting shrunk onto one sheet.
    enum Fit: String, CaseIterable, Codable { case width, sheet }

    /// A picture's sharpness: pixels for each unit of the page (a usual page is 1000 units wide).
    enum Sharpness: Int, CaseIterable, Codable {
        case standard = 2, high = 4
        var title: String { self == .standard ? "Standard" : "High" }
    }

    struct Options: Equatable, Codable {
        var format = Format.letter
        var landscape = false
        var fit = Fit.width
        /// Leave out the empty paper above, below and beside the writing.
        var trim = true
        /// The page's lines or grid, as written on.
        var lines = true
        /// The name and day at the top of each sheet, and page numbers at the foot.
        var heading = true
        var sharpness = Sharpness.high
        /// Tape lifted, what's under it shown (faintly tinted where the tape was): for sharing the
        /// page whole. Off, the tape hides what it covers, as on the page (DrawingTape).
        var revealTape = false

        init() {}

        /// Kept as JSON on this device (the export sheet's choices); a missing field keeps its default.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Options()
            format = (try? c.decodeIfPresent(Format.self, forKey: .format)) ?? d.format
            landscape = (try? c.decodeIfPresent(Bool.self, forKey: .landscape)) ?? d.landscape
            fit = (try? c.decodeIfPresent(Fit.self, forKey: .fit)) ?? d.fit
            trim = (try? c.decodeIfPresent(Bool.self, forKey: .trim)) ?? d.trim
            lines = (try? c.decodeIfPresent(Bool.self, forKey: .lines)) ?? d.lines
            heading = (try? c.decodeIfPresent(Bool.self, forKey: .heading)) ?? d.heading
            sharpness = (try? c.decodeIfPresent(Sharpness.self, forKey: .sharpness)) ?? d.sharpness
            revealTape = (try? c.decodeIfPresent(Bool.self, forKey: .revealTape)) ?? d.revealTape
        }

        static let key = "handwritingExportOptions"

        static func decoded(_ json: String) -> Options {
            (try? JSONDecoder().decode(Options.self, from: Data(json.utf8))) ?? Options()
        }

        var json: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    }

    /// What's exported: the pages of handwriting, in order, and what the heading calls them.
    struct Source: Identifiable {
        let id = UUID()
        /// "Romans 8:28–30", a note's own name, or a sermon's title.
        var title: String
        /// The rest of the heading: the passage under a named note, the day.
        var subtitle: String
        var drawings: [DrawingData]
        /// Pages left out for having nothing on them (W1-34, lane ni-ink): no strokes, words,
        /// shapes or tape. With every page blank, `drawings` is empty and nothing is offered.
        var blankLeftOut = 0
    }

    /// A page with something on it to export: strokes, words, shapes or tape (the set a drawing
    /// needs to be saved at all, DrawingFormat.checked).
    nonisolated static func hasWriting(_ d: DrawingData) -> Bool {
        !d.strokes.isEmpty || !d.texts.isEmpty || !d.shapes.isEmpty || !d.tapes.isEmpty
    }

    /// "2 pages of handwriting", "1 page of handwriting", or that there's none.
    nonisolated static func pagesLine(_ source: Source) -> String {
        let n = source.drawings.count
        guard n > 0 else { return source.blankLeftOut == 1 ? "Its page has no handwriting to export" : "Its pages have no handwriting to export" }
        let pages = n == 1 ? "1 page of handwriting" : "\(n) pages of handwriting"
        return source.blankLeftOut == 0 ? pages : pages + " (\(source.blankLeftOut) blank left out)"
    }

    // MARK: Laying out the sheets

    /// A part of one page of handwriting on a sheet.
    struct Placement: Equatable {
        var drawing: Int
        /// The part of the page, in its units.
        var region: CGRect
        /// Where it's drawn on the sheet, in points.
        var frame: CGRect
    }

    /// One page of the PDF (or the whole picture), in points.
    struct Sheet: Equatable {
        var size: CGSize
        var placements: [Placement]
        /// Where the heading goes and the page number, if they're shown.
        var heading: CGRect?
        var footer: CGRect?
    }

    static let margin: CGFloat = 36  // half an inch round the paper's edge
    static let headingHeight: CGFloat = 26
    static let footerHeight: CGFloat = 20
    /// Room left round the writing when the empty paper is trimmed, in units.
    static let trimMargin = 32.0
    /// A trimmed page keeps at least the usual page's width (or its own), so a few words written on
    /// one side aren't blown up to fill the paper.
    static let leastWidth = DrawingFormat.width
    /// A sheet is cut between two lines of writing only where at least this much of it is used.
    static let leastFill = 0.6
    /// How far a page filling the paper's width may shrink to need one sheet fewer (the last few
    /// lines of a page left alone on a sheet of their own).
    static let shrinks: [CGFloat] = [0.96, 0.92, 0.88]
    /// The heading's band over a zoomable page or the picture, and the room between pages there.
    static let bandHeight: CGFloat = 64
    static let gap: CGFloat = 40

    /// The part of a page to export: the page, or the writing on it with room round it (the whole
    /// width kept up to the usual page's, about the writing's middle).
    static func region(_ d: DrawingData, trim: Bool) -> CGRect {
        let page = CGRect(x: 0, y: 0, width: Double(max(d.width, 1)), height: Double(max(d.height, 1)))
        guard trim, let ink = DrawingPreview.inkBounds(d)?.insetBy(dx: -trimMargin, dy: -trimMargin).intersection(page),
              !ink.isNull, ink.height >= 1 else { return page }
        var x0 = ink.minX, x1 = ink.maxX
        let least = min(page.width, leastWidth)
        if x1 - x0 < least {
            x0 = min(max(0, ink.midX - least / 2), page.width - least)
            x1 = x0 + least
        }
        return CGRect(x: x0, y: ink.minY, width: x1 - x0, height: ink.height)
    }

    /// Where a page of handwriting is cut into sheets `slice` units tall: in the space between two
    /// lines of writing in each sheet's lower part when there's one, else straight across. The
    /// tops and bottoms of the parts, in the page's units, from the region's top to its foot.
    static func cuts(_ d: DrawingData, region: CGRect, slice: Double) -> [ClosedRange<Double>] {
        let slice = max(slice, 1)
        // The writing's extent down the page: each stroke's and text box's, merged where they meet.
        var spans = (d.strokes.compactMap(DrawingPreview.bounds(of:)) + d.texts.map(DrawingTexts.bounds) + d.objectBounds)
            .filter { $0.intersects(region) }
            .map { (Double($0.minY), Double($0.maxY)) }
            .sorted { $0.0 < $1.0 }
        var merged: [(Double, Double)] = []
        for s in spans {
            if let last = merged.last, s.0 <= last.1 { merged[merged.count - 1].1 = max(last.1, s.1) } else { merged.append(s) }
        }
        spans = merged
        var parts: [ClosedRange<Double>] = []
        var top = Double(region.minY)
        let bottom = Double(region.maxY)
        while bottom - top > slice + 0.5 {
            let target = top + slice, least = top + slice * leastFill
            var cut = target
            if let i = spans.firstIndex(where: { $0.0 < target && $0.1 > target }) {
                // A line of writing crosses the sheet's foot: end the sheet in the space above it,
                // half way down that space, if that leaves the sheet full enough.
                let lineTop = spans[i].0, above = i > 0 ? max(spans[i - 1].1, top) : top
                let middle = (above + lineTop) / 2
                if lineTop >= least { cut = max(middle, least) }
            }
            parts.append(top...cut)
            top = cut
        }
        parts.append(top...max(top, bottom))
        return parts
    }

    /// The sheets for these pages of handwriting.
    static func sheets(_ drawings: [DrawingData], options o: Options) -> [Sheet] {
        let regions = drawings.map { region($0, trim: o.trim) }
        if let upright = o.format.paper {
            let paper = o.landscape ? CGSize(width: upright.height, height: upright.width) : upright
            let head = o.heading ? headingHeight : 0, foot = o.heading ? footerHeight : 0
            let content = CGRect(x: margin, y: margin + head, width: paper.width - 2 * margin, height: paper.height - 2 * margin - head - foot)
            let heading = o.heading ? CGRect(x: margin, y: margin, width: content.width, height: headingHeight - 8) : nil
            let footer = o.heading ? CGRect(x: margin, y: paper.height - margin - footerHeight + 6, width: content.width, height: footerHeight - 6) : nil
            var sheets: [Sheet] = []
            for (i, r) in regions.enumerated() {
                if o.fit == .sheet {
                    let scale = min(content.width / r.width, content.height / r.height)
                    let size = CGSize(width: r.width * scale, height: r.height * scale)
                    let frame = CGRect(x: content.minX + (content.width - size.width) / 2, y: content.minY, width: size.width, height: size.height)
                    sheets.append(Sheet(size: paper, placements: [Placement(drawing: i, region: r, frame: frame)], heading: heading, footer: footer))
                    continue
                }
                // The paper's width; a little less if that saves a sheet with a few lines on it.
                let full = content.width / r.width
                var scale = full, parts = cuts(drawings[i], region: r, slice: content.height / full)
                for shrink in shrinks where parts.count > 1 {
                    let fewer = cuts(drawings[i], region: r, slice: content.height / (full * shrink))
                    if fewer.count < parts.count { scale = full * shrink; parts = fewer; break }
                }
                let width = r.width * scale
                for part in parts {
                    let piece = CGRect(x: r.minX, y: part.lowerBound, width: r.width, height: part.upperBound - part.lowerBound)
                    let frame = CGRect(x: content.minX + (content.width - width) / 2, y: content.minY, width: width, height: piece.height * scale)
                    sheets.append(Sheet(size: paper, placements: [Placement(drawing: i, region: piece, frame: frame)], heading: heading, footer: footer))
                }
            }
            return sheets
        }
        // At the page's own size, a point a unit, under a band for the heading.
        let band = o.heading ? bandHeight : 0
        func headed(_ width: CGFloat) -> CGRect? { o.heading ? CGRect(x: 24, y: 18, width: width - 48, height: band - 30) : nil }
        if o.format == .onePage {
            return regions.enumerated().map { i, r in
                // A PDF page is at most 14,400 points a side: a page taller than that (grown past the old
                // limit, lane tall-pages) is drawn smaller to fit, still as lines (a point is then less
                // than a unit). The band keeps its size.
                let scale = min(1, (pdfMaxSide - band) / max(r.height, 1))
                let size = CGSize(width: r.width * scale, height: r.height * scale)
                return Sheet(size: CGSize(width: size.width, height: size.height + band),
                             placements: [Placement(drawing: i, region: r, frame: CGRect(x: 0, y: band, width: size.width, height: size.height))],
                             heading: headed(size.width), footer: nil)
            }
        }
        // The picture: every page, one under another, each at its own size, centred.
        let width = regions.map(\.width).max() ?? CGFloat(DrawingFormat.width)
        var y = band, placements: [Placement] = []
        for (i, r) in regions.enumerated() {
            if i > 0 { y += gap }
            placements.append(Placement(drawing: i, region: r, frame: CGRect(x: (width - r.width) / 2, y: y, width: r.width, height: r.height)))
            y += r.height
        }
        return [Sheet(size: CGSize(width: width, height: max(y, 1)), placements: placements, heading: headed(width), footer: nil)]
    }

    /// The longest side a PDF page may have, in points (the format's 200 inches).
    static let pdfMaxSide: CGFloat = 14_400

    // MARK: Pictures

    /// The most pixels a picture has (about what a phone opens without trouble), and on a side.
    static let maxPixels = 40_000_000.0
    static let maxSide = 16_000.0

    /// Pixels a point for a picture this big: the sharpness asked for, within the limits.
    static func pixelScale(_ size: CGSize, sharpness: Sharpness) -> CGFloat {
        let area = max(1, Double(size.width * size.height)), side = max(1, Double(max(size.width, size.height)))
        return CGFloat(max(0.25, min(Double(sharpness.rawValue), maxSide / side, (maxPixels / area).squareRoot())))
    }

    static func pixelSize(_ size: CGSize, sharpness: Sharpness) -> (width: Int, height: Int) {
        let s = pixelScale(size, sharpness: sharpness)
        return (Int((size.width * s).rounded()), Int((size.height * s).rounded()))
    }

    // MARK: Files

    /// A name for the file, without its extension: what it shows, then "handwriting".
    static func filename(_ title: String) -> String {
        let cleaned = safeName(title)
        return String((cleaned.isEmpty ? "Handwriting" : cleaned + " handwriting").prefix(120))
    }

    /// Text that can name a file on any of the devices: no colons, slashes or control characters.
    static func safeName(_ text: String) -> String {
        text.replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: "/", with: "-")
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    }

    /// Where Claude's `exportHandwriting` op saves its files (Native/Exports, docs/claude-ops.md);
    /// tests point it at a folder of their own.
    @MainActor static var exportsFolder = Store.folder.appending(path: "Exports", directoryHint: .isDirectory)

    /// The file saved in `folder` under `name` (its extension added; the export's own name if none),
    /// replacing one of that name.
    @MainActor static func save(_ source: Source, options: Options, name: String? = nil, in folder: URL? = nil) throws -> URL {
        let data = try file(source, options: options)
        let folder = folder ?? exportsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var base = name.map(safeName) ?? ""
        if base.lowercased().hasSuffix("." + options.format.fileExtension) { base = String(base.dropLast(options.format.fileExtension.count + 1)) }
        if base.isEmpty { base = filename(source.title) }
        let url = folder.appending(path: String(base.prefix(120)) + "." + options.format.fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    enum Failure: LocalizedError {
        case nothing, render
        var errorDescription: String? {
            switch self {
            case .nothing: "There's no handwriting to export"
            case .render: "The handwriting couldn't be drawn into a file"
            }
        }
    }

    /// The file made on a worker, for the export and share sheets: taps and the Pencil are answered
    /// while a long sermon's pages are drawn (wol-1015-handwriting-export-main-thread: the sheet drew
    /// the whole file on the main actor). `began` is called on the worker as the drawing starts (tests).
    static func make(_ source: Source, options: Options, began: @escaping @Sendable () -> Void = {}) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            began()
            return try file(source, options: options)
        }.value
    }

    /// A made file with the choices it was made with. The sheet's choices stay live while a long file
    /// is drawn; Save… and Print… go by these, so a PDF begun before Picture was picked isn't saved
    /// as a .png, nor printed on the paper picked since (wol-1015-export-sheet-options-race).
    struct Made {
        let data: Data
        let options: Options
        var contentType: UTType { options.format.contentType }
    }

    /// `make`, keeping the choices with the file.
    static func prepared(_ source: Source, options: Options, began: @escaping @Sendable () -> Void = {}) async throws -> Made {
        Made(data: try await make(source, options: options, began: began), options: options)
    }

    /// The file: a PDF, or a PNG. Drawn with Core Graphics alone (`draw`), so on any thread.
    static func file(_ source: Source, options: Options) throws -> Data {
        guard source.drawings.contains(where: hasWriting) else { throw Failure.nothing }
        return options.format.isPDF ? try pdf(source, options: options) : try png(source, options: options)
    }

    static func pdf(_ source: Source, options: Options) throws -> Data {
        let sheets = sheets(source.drawings, options: options)
        guard let first = sheets.first else { throw Failure.nothing }
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: first.size)
        let info: [CFString: Any] = [kCGPDFContextTitle: source.title.isEmpty ? "Handwriting" : source.title,
                                     kCGPDFContextCreator: "Words of Life"]
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let pdf = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { throw Failure.render }
        for (n, sheet) in sheets.enumerated() {
            var media = CGRect(origin: .zero, size: sheet.size)
            let page = [kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size) as CFData] as CFDictionary
            pdf.beginPDFPage(page)
            pdf.saveGState()
            // A PDF page runs upwards; the sheet is laid out downwards, as on screen.
            pdf.translateBy(x: 0, y: sheet.size.height)
            pdf.scaleBy(x: 1, y: -1)
            draw(sheet, source: source, options: options, number: n + 1, of: sheets.count, in: pdf)
            pdf.restoreGState()
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return out as Data
    }

    static func png(_ source: Source, options: Options) throws -> Data {
        guard let sheet = sheets(source.drawings, options: options).first else { throw Failure.nothing }
        let scale = pixelScale(sheet.size, sharpness: options.sharpness)
        let px = pixelSize(sheet.size, sharpness: options.sharpness)
        guard px.width > 0, px.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: px.width, height: px.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.render }
        // A bitmap runs upwards too.
        cg.translateBy(x: 0, y: CGFloat(px.height))
        cg.scaleBy(x: scale, y: -scale)
        draw(sheet, source: source, options: options, number: 1, of: 1, in: cg)
        guard let image = cg.makeImage() else { throw Failure.render }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { throw Failure.render }
        // Its resolution said as 72 dots an inch a point, so it opens at its size, sharp when zoomed.
        let dpi = 72 * Double(scale)
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.render }
        return out as Data
    }

    // MARK: Drawing a sheet

    /// Draws one sheet into a context whose units are the sheet's points and whose y runs down:
    /// white, the handwriting's parts on their paper, a faint rule between a picture's pages, and
    /// the heading and page number. In a PDF the ink is lines and the words are text, so it's
    /// sharp at any zoom and its words can be found.
    static func draw(_ sheet: Sheet, source: Source, options: Options, number: Int, of count: Int, in cg: CGContext) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setFillColor(gray: 1, alpha: 1)
        cg.fill(CGRect(origin: .zero, size: sheet.size))
        for p in sheet.placements { draw(p, source: source, options: options, in: cg) }
        // Between the picture's pages, a faint rule across the middle of the gap.
        cg.setFillColor(gray: 0.82, alpha: 1)
        for rule in rules(sheet) { cg.fill(rule) }
        if let h = sheet.heading { drawHeading(in: h, source: source, options: options, cg) }
        if let f = sheet.footer, count > 1 { drawFooter(in: f, number: number, of: count, cg) }
    }

    /// One part of a page of handwriting, in its frame on the sheet. `zoom`: the preview's.
    static func draw(_ p: Placement, source: Source, options: Options, in cg: CGContext, zoom: CGFloat = 1) {
        let scale = p.frame.width / max(p.region.width, 1)
        cg.saveGState()
        cg.clip(to: p.frame)
        cg.translateBy(x: p.frame.minX - p.region.minX * scale, y: p.frame.minY - p.region.minY * scale)
        cg.scaleBy(x: scale, y: scale)
        paint(SheetView.piece(source.drawings[p.drawing], p.region, lines: options.lines), in: cg, scale: scale * zoom, revealTape: options.revealTape)
        cg.restoreGState()
    }

    /// The faint rules across the middle of the gaps between a picture's pages.
    static func rules(_ sheet: Sheet) -> [CGRect] {
        sheet.placements.dropFirst().map { CGRect(x: sheet.size.width * 0.05, y: $0.frame.minY - gap / 2, width: sheet.size.width * 0.9, height: 2) }
    }

    /// The title at the left and the subtitle at the right, on one line at the band's foot, each
    /// cut short with … when both don't fit (the subtitle keeps at least half the room).
    static func drawHeading(in h: CGRect, source: Source, options: Options, _ cg: CGContext) {
        let paged = options.format.isPaged
        let title = Words(source.title, size: paged ? 12 : 22, semibold: true, gray: 0.12)
        let subtitle = Words(source.subtitle, size: paged ? 10 : 16, gray: 0.4)
        let room = max(0, h.width - 32)
        let subtitleWidth = min(subtitle.width, max(room / 2, room - title.width))
        let baseline = h.maxY - max(title.descent, subtitle.descent)
        title.draw(in: cg, x: h.minX, baseline: baseline, width: room - subtitleWidth)
        subtitle.draw(in: cg, x: h.maxX - subtitleWidth, baseline: baseline, width: subtitleWidth)
    }

    /// "2 of 5", centred in the footer.
    static func drawFooter(in f: CGRect, number: Int, of count: Int, _ cg: CGContext) {
        let words = Words("\(number) of \(count)", size: 9, gray: 0.45)
        words.draw(in: cg, x: f.midX - words.width / 2, baseline: f.midY + (words.ascent - words.descent) / 2, width: words.width)
    }

    /// A page of handwriting on its light paper, in its own units, the context scaled to them
    /// (`scale` points a unit as shown, for the paper's thinnest lines): DrawingPicture.paint's
    /// paper, shapes, text boxes, ink and tape, in Core Graphics alone.
    static func paint(_ data: DrawingData, in cg: CGContext, scale: CGFloat, revealTape: Bool, dark: Bool = false, background: Bool = true) {
        let colors = dark ? DrawingFormat.nativePaper.dark : DrawingFormat.nativePaper.light
        let width = CGFloat(max(data.width, 1)), height = CGFloat(data.height)
        if background {
            cg.setFillColor(DrawingTexts.cgColor(colors.fill))
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let gap = CGFloat(DrawingFormat.lineGap)
        // Lines under a point apart would only grey the paper.
        let ruled = gap * scale >= 1
        if ruled, DrawingFormat.ruling(data.paper) == "dotted" {
            // A dot where the grid's lines would cross.
            let r = max(0.6 / scale, DrawingFormat.dotRadius)
            for p in DrawingFormat.paperDots(width: width, height: height) {
                cg.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            }
            cg.setFillColor(DrawingTexts.cgColor(colors.rule))
            cg.fillPath()
        } else if ruled, DrawingFormat.ruling(data.paper) != "plain" {
            var y = gap
            while y < height { cg.move(to: CGPoint(x: 0, y: y)); cg.addLine(to: CGPoint(x: width, y: y)); y += gap }
            if DrawingFormat.ruling(data.paper) == "grid" {
                var x = gap
                while x < width { cg.move(to: CGPoint(x: x, y: 0)); cg.addLine(to: CGPoint(x: x, y: height)); x += gap }
            }
            cg.setStrokeColor(DrawingTexts.cgColor(colors.rule))
            cg.setLineWidth(max(0.5 / scale, 1))
            cg.strokePath()
        }
        // Shapes lie on the paper under everything; text boxes under the ink, unless brought to the
        // front, as on the canvas; tape over everything.
        for s in data.shapes { DrawingShapes.draw(s, in: cg, dark: dark) }
        for t in data.texts where !t.front { DrawingTexts.draw(t, in: cg, dark: dark) }
        for stroke in data.strokes { StrokeArt.draw(stroke, in: cg, dark: dark) }
        for t in data.texts where t.front { DrawingTexts.draw(t, in: cg, dark: dark) }
        for t in data.tapes { DrawingTape.draw(t, in: cg, dark: dark, revealed: revealTape) }
    }

    /// A line of the heading in the system font, drawn with CoreText into a context whose y runs down.
    struct Words {
        let attributes: [NSAttributedString.Key: Any]
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat

        init(_ text: String, size: CGFloat, semibold: Bool = false, gray: CGFloat) {
            var font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            if semibold {
                let traits = [kCTFontWeightTrait: 0.3 as CGFloat] as CFDictionary
                let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(font), [kCTFontTraitsAttribute: traits] as CFDictionary)
                font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
            }
            attributes = [.init(kCTFontAttributeName as String): font,
                          .init(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1)]
            line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            self.ascent = ascent
            self.descent = descent
        }

        /// At most `room` wide, cut short with … when it's longer.
        func draw(in cg: CGContext, x: CGFloat, baseline: CGFloat, width room: CGFloat) {
            guard room > 0 else { return }
            var shown = line
            if width > room + 0.5 {
                let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
                guard let cut = CTLineCreateTruncatedLine(line, Double(room), .end, ellipsis) else { return }
                shown = cut
            }
            cg.saveGState()
            // CoreText draws upwards: flip about the baseline.
            cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            cg.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(shown, cg)
            cg.restoreGState()
        }
    }

    /// One sheet as drawn, for the export sheet's preview: the same drawing as the file's, at the
    /// preview's size (`zoom`), not a picture of it shrunk. Each page of handwriting in a Canvas of
    /// its own, so a long picture's preview is never one layer taller than the screen can hold.
    struct SheetView: View {
        let sheet: Sheet
        let source: Source
        let options: Options
        let number: Int
        let of: Int
        var zoom: CGFloat = 1

        var body: some View {
            let z = zoom
            ZStack(alignment: .topLeading) {
                Color.white
                ForEach(Array(sheet.placements.enumerated()), id: \.offset) { _, p in
                    canvas(over: p.frame) { cg in HandwritingExport.draw(p, source: source, options: options, in: cg, zoom: z) }
                }
                ForEach(Array(HandwritingExport.rules(sheet).enumerated()), id: \.offset) { _, rule in
                    Rectangle().fill(Color(white: 0.82))
                        .frame(width: rule.width * z, height: max(1, rule.height * z))
                        .offset(x: rule.minX * z, y: rule.minY * z)
                }
                if let h = sheet.heading {
                    canvas(over: h) { cg in HandwritingExport.drawHeading(in: h, source: source, options: options, cg) }
                }
                if let f = sheet.footer, of > 1 {
                    canvas(over: f) { cg in HandwritingExport.drawFooter(in: f, number: number, of: of, cg) }
                }
            }
            .frame(width: sheet.size.width * z, height: sheet.size.height * z, alignment: .topLeading)
            .clipped()
        }

        /// A Canvas over `frame` (in the sheet's points) drawing in the sheet's points.
        private func canvas(over frame: CGRect, _ drawing: @escaping (CGContext) -> Void) -> some View {
            let z = zoom
            return Canvas { context, _ in
                context.withCGContext { cg in
                    cg.scaleBy(x: z, y: z)
                    cg.translateBy(x: -frame.minX, y: -frame.minY)
                    drawing(cg)
                }
            }
            .frame(width: frame.width * z, height: frame.height * z)
            .offset(x: frame.minX * z, y: frame.minY * z)
        }

        /// The page with only what reaches into this part (so a PDF of a long page doesn't carry
        /// every stroke on every sheet), on plain paper if the lines are left out.
        static func piece(_ d: DrawingData, _ region: CGRect, lines: Bool) -> DrawingData {
            d.cropped(to: region, paper: lines ? d.paper : "plain")
        }
    }

    /// A part of a page of handwriting, drawn to fill its frame, on light paper.
    struct Part: View {
        let data: DrawingData
        let region: CGRect
        var revealTape = false

        var body: some View {
            Canvas { context, size in
                let scale = size.width / max(region.width, 1)
                context.clip(to: Path(CGRect(origin: .zero, size: size)))
                context.translateBy(x: -region.minX * scale, y: -region.minY * scale)
                DrawingPicture.paint(data, in: &context, size: CGSize(width: CGFloat(data.width) * scale, height: CGFloat(data.height) * scale), dark: false,
                                     revealAll: revealTape)
            }
        }
    }
}

/// The file as the share sheet takes it: made when it's shared, under the export's name.
struct HandwritingFile: Transferable {
    let source: HandwritingExport.Source
    let options: HandwritingExport.Options

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { file in SentTransferredFile(try await file.written()) }
            .exportingCondition { $0.options.format.isPDF }
        FileRepresentation(exportedContentType: .png) { file in SentTransferredFile(try await file.written()) }
            .exportingCondition { !$0.options.format.isPDF }
    }

    /// Written to a folder of its own in the temporary folder, so it goes out under its own name.
    func written() async throws -> URL {
        let data = try await HandwritingExport.make(source, options: options)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Handwriting \(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: HandwritingExport.filename(source.title) + "." + options.format.fileExtension)
        try data.write(to: url)
        return url
    }
}

/// A made PDF or picture, for Save…, with its own kind (the format it was made in, not the
/// sheet's choice by the time it's saved).
struct HandwritingFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf, .png] }
    var data: Data
    var contentType: UTType
    init(_ made: HandwritingExport.Made) { data = made.data; contentType = made.contentType }
    init(data: Data, contentType: UTType) { self.data = data; self.contentType = contentType }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        contentType = configuration.contentType
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension AppModel {
    func notePages(_ note: Note) -> [(String, DrawingData?)] {
        _ = revision; _ = writingRevision
        if historyIsFresh { return [] }
        if case .asOf(let at) = historyMode {
            let data = historyData
            let leafID = actions.handwritingLeafUID(note)
            if let leaf = data.places.first(where: { $0.kind == "leaf" && $0.id == leafID }), leaf.unavailable == nil {
                let pages = History.leafPages(data, place: leaf.id, at: at)
                guard SermonRecord.isPage(note.resource) else { return pages.map { ($0.0, Optional($0.1)) } }
                let roots = Set(data.leafVersions.filter { $0.note == note.uid }.flatMap { $0.geometries.keys })
                let parents = Dictionary(pages.compactMap { p in p.2?.continuationOf.map { (p.0,$0) } },uniquingKeysWith:{ _,b in b })
                return pages.filter { page in
                    var root = page.0, seen = Set<String>()
                    while seen.insert(root).inserted, let parent = parents[root] ?? SermonScrollKeep.writtenOn(root) { root = parent }
                    return roots.contains(root)
                }.map { ($0.0,Optional($0.1)) }
            }
            guard let body = History.noteHeads(data.revisions.filter { $0.note == note.uid && $0.at <= at }).first?.body else { return [] }
            return DrawingFormat.references(in: body).map { ($0, actions.drawing($0)) }
        }
        return actions.notePages(note)
    }
    /// The open note's pages, kept until the study, the writing, the Bible's history or the
    /// drawings the words name change: the editor's body asked at every keystroke, and each ask
    /// read the note's leaf and decoded every stroke on it (lane speed-audit).
    func notePages(_ editor: Editing) -> [(String, DrawingData?)] {
        _ = revision; _ = writingRevision
        // The stamp moves at every save in any context (LeafMigrationCache.saves), not only at this
        // window's revisions; unsaved rows in the context are read fresh and kept nowhere.
        let key = "\(editor.id)|\(studyStamp)|\(historyMode.key)|\(DrawingFormat.references(in: editor.body).joined(separator: ","))"
        let keeps = !context.hasChanges
        if keeps, let cached = editorPagesCache, cached.key == key { return cached.pages }
        ReaderWork.count("editorPageReads")
        let pages: [(String, DrawingData?)]
        if let note = editor.noteUID.flatMap(actions.note) {
            pages = historyIsNow ? actions.notePages(note, body: editor.body) : notePages(note)
        } else {
            pages = DrawingFormat.references(in: editor.body).map { ($0, actions.drawing($0)) }
        }
        if keeps { editorPagesCache = (key, pages) }
        return pages
    }
    /// Cards and the dated note editor share the named pages shown by the Bible's history.
    func noteDrawing(_ uid: String, noteUID: String?) -> DrawingData? {
        guard !historyIsFresh else { return nil }
        if case .asOf(let at) = historyMode {
            if let note = noteUID.flatMap(actions.note) {
                let pages = notePages(note), leaf = actions.handwritingLeafUID(note)
                if uid == leaf { return pages.first?.1 }
                if let exact = pages.first(where: { $0.0 == uid }) { return exact.1 }
                let page = actions.leafDrawingRoot(note.uid, drawing: uid).map { actions.handwritingPageUID(note,root:$0) } ?? uid
                return pages.first { $0.0 == page }?.1
            }
            if let leaf = actions.leaf(uid) { return History.leafPages(historyData, place: leaf.uid, at: at).first?.1 }
        }
        return actions.noteDrawing(uid, noteUID: noteUID)
    }
    /// A note's handwriting to export: its drawings (or the one asked for), under its name or place
    /// and its day.
    func handwritingSource(_ note: Note, only drawing: String? = nil) -> HandwritingExport.Source? {
        let moved = actions.noteHandwritingMoved(note)
        let root = (moved && !actions.legacyNoteDrawings(note).contains(drawing ?? "") ? drawing.flatMap { actions.leafDrawingRoot(note.uid, drawing: $0).map { actions.handwritingPageUID(note, root: $0) } } : nil) ?? drawing
        let pages = notePages(note)
        let selected = pages.contains { $0.0 == drawing } ? drawing : root
        let found = pages.filter { selected == nil || $0.0 == selected }.compactMap(\.1)
        guard !found.isEmpty else { return nil }
        let drawings = found.filter(HandwritingExport.hasWriting)
        return HandwritingExport.Source(title: handwritingTitle(note.anchor, name: note.title),
                                        subtitle: handwritingSubtitle(note.anchor, name: note.title, written: note.createdAt) + (actions.editedOnOlderDevice(note.uid) ? " · Edited on an older device" : ""),
                                        drawings: drawings, blankLeftOut: found.count - drawings.count)
    }

    /// The note being written: its drawings as saved in the study (or the one asked for).
    func handwritingSource(editing e: Editing, drawing: String? = nil) -> HandwritingExport.Source? {
        let oldDrawing = e.noteUID.flatMap(actions.note).map { actions.legacyNoteDrawings($0).contains(drawing ?? "") } ?? false
        let root = (oldDrawing ? nil : e.noteUID.flatMap(actions.note).flatMap { note in actions.leafDrawingRoot(note.uid, drawing: drawing ?? "").map { actions.handwritingPageUID(note, root: $0) } }) ?? drawing
        let pages = notePages(e)
        let selected = pages.contains { $0.0 == drawing } ? drawing : root
        let drawings = pages.filter { selected == nil || $0.0 == selected }.compactMap(\.1)
        guard !drawings.isEmpty else { return nil }
        let subtitle = handwritingSubtitle(e.anchor, name: e.titleText, written: e.noteUID.flatMap { actions.note($0)?.createdAt } ?? .now)
        let older = e.noteUID.map(actions.editedOnOlderDevice) == true ? " · Edited on an older device" : ""
        return HandwritingExport.Source(title: handwritingTitle(e.anchor, name: e.titleText),
                                                        subtitle: subtitle + older, drawings: drawings)
    }

    /// A sermon's handwriting: every page's drawings, in the sermon's order (capture, study, discussion).
    func handwritingSource(_ sermon: SermonSession) -> HandwritingExport.Source? {
        let scroll = actions.sermonStretches(sermon).flatMap { $0.pages.map(\.drawing) }
        // Held pages keep their original drawings. Moved pages are read through live pieces once.
        var seen = Set<String>()
        let legacy = actions.items(in: sermon).flatMap { item in
            actions.noteHandwritingMoved(item.note) ? actions.legacyNoteDrawings(item.note) : DrawingFormat.references(in: actions.body(item.note))
        }.filter { seen.insert($0).inserted }.compactMap { actions.drawing($0) }
        let found = scroll + legacy
        guard !found.isEmpty else { return nil }
        let drawings = found.filter(HandwritingExport.hasWriting)
        let day = SermonRecord.dayLabel(sermon.heldOn, long: true)
        return HandwritingExport.Source(title: sermon.displayTitle,
                                        subtitle: [sermon.speaker.isEmpty ? nil : sermon.speaker, day].compactMap { $0 }.joined(separator: " · "),
                                        drawings: drawings, blankLeftOut: found.count - drawings.count)
    }

    /// The heading's name: the note's own name, else its sermon's title or its passage.
    func handwritingTitle(_ anchor: Anchor, name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? heading(anchor) : name
    }

    /// The heading's other half: the passage (under a named note), and the day it was written (a
    /// sermon's own day for its page).
    func handwritingSubtitle(_ anchor: Anchor, name: String, written: Date) -> String {
        var parts: [String] = []
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(heading(anchor)) }
        let sermonDay = SermonRecord.sermonUID(of: anchor.resource).flatMap { actions.sermon($0) }.flatMap { SermonRecord.dayLabel($0.heldOn, long: true) }
        parts.append(sermonDay ?? written.formatted(date: .long, time: .omitted))
        return parts.joined(separator: " · ")
    }
}
