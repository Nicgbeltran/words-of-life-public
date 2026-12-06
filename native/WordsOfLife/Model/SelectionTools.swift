import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// The GoodNotes eraser and lasso features after 0.61 (docs/goodnotes-parity.md, "Eraser" and
// "Lasso"; docs/native-plan.md decision 75), shared by the iPad's canvas (CanvasTools) and the
// Mac's (StrokeTools): Auto-deselect, Included in Selection, Take Screenshot and Convert to Text.

// MARK: - Auto-deselect and Included in Selection

extension DrawingTools {
    /// GoodNotes' Included in Selection (the lasso's options; measured in Goodnotes 7.1 as
    /// Handwriting, Images, Shapes, Arrows, Text Boxes, Equations, Tape, Sticky Notes): the kinds of
    /// thing on this page the lasso can take. The highlighter has a switch of its own here
    /// (GoodNotes counts it as handwriting), so a loop round highlighted words can leave the
    /// highlight behind, or take only it. A new kind (shapes, tape) is a case here, a switch in
    /// `lassoTakes` and `setLasso`, and its strokes' kind in `of(tool:)`.
    enum LassoKind: String, CaseIterable, Identifiable {
        /// Shapes and tape: the Shapes and Tape tools' (DrawingShapes, DrawingTape; decision 76).
        case handwriting, highlighter, text, shapes, tape
        var id: String { rawValue }

        var title: String {
            switch self {
            case .handwriting: "Handwriting"
            case .highlighter: "Highlighter"
            case .text: "Text Boxes"
            case .shapes: "Shapes"
            case .tape: "Tape"
            }
        }

        var symbol: String {
            switch self {
            case .handwriting: "pencil.tip"
            case .highlighter: "highlighter"
            case .text: "textformat"
            case .shapes: "square.on.circle"
            case .tape: "bandage"
            }
        }

        /// A stroke's kind, by its tool in the shared format ("pen", "marker").
        static func of(tool: String) -> LassoKind { tool == "marker" ? .highlighter : .handwriting }
    }

    func lassoTakes(_ kind: LassoKind) -> Bool {
        switch kind {
        case .handwriting: lassoInk
        case .highlighter: lassoMarker
        case .text: lassoText
        case .shapes: lassoShapes
        case .tape: lassoTape
        }
    }

    /// Whether the lasso takes a stroke drawn with this tool.
    func lassoTakes(tool: String) -> Bool { lassoTakes(LassoKind.of(tool: tool)) }

    /// Turns a kind on or off. The last one on stays on: a lasso that takes nothing would seem broken.
    mutating func setLasso(_ kind: LassoKind, takes: Bool) {
        if !takes, LassoKind.allCases.filter({ $0 != kind }).allSatisfy({ !lassoTakes($0) }) { return }
        switch kind {
        case .handwriting: lassoInk = takes
        case .highlighter: lassoMarker = takes
        case .text: lassoText = takes
        case .shapes: lassoShapes = takes
        case .tape: lassoTape = takes
        }
    }

    var lassoTakesAll: Bool { LassoKind.allCases.allSatisfy(lassoTakes) }

    /// What the lasso takes, in words for its button: "Everything", or the kinds it takes.
    var lassoTakesSummary: String {
        let kinds = LassoKind.allCases.filter(lassoTakes)
        if kinds.count == LassoKind.allCases.count { return "Everything" }
        if kinds.count == 1 { return kinds[0].title + " only" }
        return kinds.map(\.title).joined(separator: ", ")
    }

    /// The eraser lifted. With Auto-deselect on, back to the tool before it, as GoodNotes does
    /// (the pen, when that was the eraser too or a tool this device hasn't). True when it changed.
    @discardableResult
    mutating func erased(available: [Mode] = Mode.allCases) -> Bool {
        guard mode == .eraser, autoDeselect else { return false }
        select(previous != .eraser && available.contains(previous) ? previous : .ball)
        return true
    }
}

// MARK: - Take Screenshot

/// GoodNotes' Take Screenshot: what the lasso holds, as a picture to paste or send. Only what's
/// chosen (the strokes and text boxes the lasso took, as Included in Selection let it), on white,
/// with a little room round it: not the page's lines, which look like a mistake pasted into a
/// message or a document, and not dim paper, which is for a dark room, not for the people it's
/// sent to (as the handwriting export, decision 63). Three pixels a unit, so a line of writing
/// pastes sharp, and never more than 4096 pixels a side however tall the selection (a text box
/// of hundreds of lines comes out smaller rather than bigger); a very narrow one gets white either
/// side, so the picture is at least 64 pixels across.
enum SelectionPicture {
    static let margin = 16.0
    static let pixelsPerUnit = 3.0
    static let maxSide = 4096.0
    static let leastSide = 64.0

    /// The part of the page the picture shows: what's chosen and the margin round it, widened (or
    /// heightened) about its middle where it would be under 64 pixels.
    static func region(_ d: DrawingData) -> CGRect? {
        guard let ink = DrawingPreview.inkBounds(d)?.insetBy(dx: -margin, dy: -margin) else { return nil }
        let least = leastSide / Double(scale(ink))
        return ink.insetBy(dx: -max(0, least - ink.width) / 2, dy: -max(0, least - ink.height) / 2)
    }

    /// Pixels a unit for a region this big: three, or fewer to keep its longer side within 4096
    /// pixels (a hair under, so rounding never takes it over).
    static func scale(_ region: CGRect) -> CGFloat {
        CGFloat(min(pixelsPerUnit, (maxSide - 0.5) / max(1, Double(max(region.width, region.height)))))
    }

    /// The picture's size in pixels.
    static func pixelSize(_ region: CGRect) -> (width: Int, height: Int) {
        let s = scale(region)
        return (max(1, Int((region.width * s).rounded())), max(1, Int((region.height * s).rounded())))
    }

    /// The chosen things drawn as a PNG.
    @MainActor static func png(_ d: DrawingData) throws -> Data {
        guard let region = region(d) else { throw HandwritingExport.Failure.nothing }
        // Shapes and tape the lasso took come too (decision 76); the tape down, as on the page.
        var plain = d
        plain.paper = "plain"
        let view = ZStack {
            Color.white
            HandwritingExport.Part(data: plain, region: region)
        }
        .frame(width: region.width, height: region.height)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(region.size)
        let scale = scale(region)
        renderer.scale = scale
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { throw HandwritingExport.Failure.render }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw HandwritingExport.Failure.render
        }
        let dpi = 72 * Double(scale)
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw HandwritingExport.Failure.render }
        return out as Data
    }

    /// A name for the file: "Romans 8.28 screenshot.png" (its extension added by whoever saves it).
    static func filename(_ title: String) -> String {
        let cleaned = HandwritingExport.safeName(title)
        return String((cleaned.isEmpty ? "Handwriting screenshot" : cleaned + " screenshot").prefix(120))
    }
}

/// Pictures put on the clipboard (Take Screenshot). Swappable, so tests never touch the real
/// clipboard; a debug build run with `WOL_CLIPBOARD_FILE=<path>` (the iPad's UI tests) writes the
/// PNG to that file instead.
@MainActor
enum PictureClipboard {
    static var copy: (Data) -> Void = system

    static func system(_ png: Data) {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["WOL_CLIPBOARD_FILE"] {
            try? png.write(to: URL(fileURLWithPath: path))
            return
        }
        #endif
        #if os(iOS)
        UIPasteboard.general.setItems([[UTType.png.identifier: png]])
        #else
        let board = NSPasteboard.general
        board.clearContents()
        // PNG for most apps, TIFF for the older ones that only take that.
        board.declareTypes([.png, .tiff], owner: nil)
        board.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation { board.setData(tiff, forType: .tiff) }
        #endif
    }
}

/// A PNG made from the selection, for the share sheet: written under its own name when it's shared.
struct SelectionPictureFile: Transferable {
    let png: Data
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .png) { file in
            let folder = FileManager.default.temporaryDirectory.appending(path: "Screenshot \(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: file.name + ".png")
            try file.png.write(to: url)
            return SentTransferredFile(url)
        }
    }
}

// MARK: - Convert to Text

/// GoodNotes' Convert (the lasso's Convert to Text): the handwriting the lasso holds read by Apple's
/// on-device recognition (HandwritingReading: Vision's accurate recognizer with language correction,
/// English, offline, on the iPad and the Mac alike), shown to be checked and corrected, then put on
/// the page as a text box in the handwriting's place: its top left where the ink began, as wide as
/// the ink (wider when a typed line needs it, never past the page), its words about as tall as the
/// handwriting and its lines as far apart, in the ink's colour and the Text tool's font. Only the
/// pen's strokes are read and replaced: a highlighter's wash stays, and so do text boxes. One step
/// to undo brings the handwriting back.
enum HandwritingConversion {
    /// A line of handwriting as read: Vision's pieces of one line joined, left to right.
    struct Row: Equatable, Sendable {
        var text: String
        var box: CGRect
    }

    /// What was read in the selection.
    struct Reading: Equatable, Sendable {
        var rows: [Row]
        /// Where the pen's strokes are (nil when the selection has none).
        var ink: CGRect?
        /// The colour most of them are in.
        var color: String?
        /// How many pen strokes there were.
        var strokes: Int

        var words: String { rows.map(\.text).joined(separator: "\n") }
    }

    /// The recognizer: Vision's, through HandwritingReading (tests count its calls).
    static var recognize: (DrawingData) -> [HandwritingReading.Line] = HandwritingReading.read

    /// The selection's pen strokes, read. Synchronous (a second or two for a big selection): call
    /// it off the main thread.
    static func read(_ selection: DrawingData) -> Reading {
        let pen = penOnly(selection)
        guard HandwritingReading.penBounds(pen) != nil else { return reading(selection, lines: []) }
        return reading(selection, lines: recognize(pen))
    }

    /// What's read of the selection from lines read already, with no recognition run: the lines
    /// (a page's reading, HandwritingIndex's, which the Mac makes in the background) whose middle
    /// is within the selection's pen strokes. Claude's op reads this way, on the main thread.
    static func reading(_ selection: DrawingData, lines: [HandwritingReading.Line]) -> Reading {
        let pen = penOnly(selection)
        guard let ink = HandwritingReading.penBounds(pen) else { return Reading(rows: [], ink: nil, color: nil, strokes: 0) }
        let within = lines.filter { ink.insetBy(dx: -4, dy: -4).contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
        return Reading(rows: rows(within), ink: ink, color: color(of: pen.strokes), strokes: pen.strokes.count)
    }

    /// The page with only its pen strokes: what's read, and what's replaced.
    static func penOnly(_ d: DrawingData) -> DrawingData {
        DrawingData(v: d.v, width: d.width, height: d.height, paper: "plain", strokes: d.strokes.filter { $0.tool != "marker" })
    }

    /// Vision's lines grouped into the lines written: pieces that share most of their height are
    /// one line, read left to right; lines top to bottom.
    static func rows(_ lines: [HandwritingReading.Line]) -> [Row] {
        var groups: [[HandwritingReading.Line]] = []
        var spans: [CGRect] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let span = spans.last {
                let overlap = min(span.maxY, line.box.maxY) - max(span.minY, line.box.minY)
                if overlap >= 0.5 * min(span.height, line.box.height) {
                    groups[groups.count - 1].append(line)
                    spans[spans.count - 1] = span.union(line.box)
                    continue
                }
            }
            groups.append([line])
            spans.append(line.box)
        }
        return zip(groups, spans).map { group, span in
            Row(text: group.sorted { $0.x < $1.x }.map(\.text).joined(separator: " "), box: span)
        }
    }

    /// The lines run together into one paragraph.
    static func joined(_ words: String) -> String {
        words.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The colour most of the strokes are in.
    static func color(of strokes: [DrawingData.Stroke]) -> String? {
        var counts: [String: Int] = [:]
        for s in strokes { counts[s.color, default: 0] += 1 }
        return strokes.map(\.color).first { counts[$0] == counts.values.max() }
    }

    /// How tall a line Vision reads is, in text sizes: from the tops of tall letters to the tails
    /// below the line, about the size (0.98 on writing traced from Helvetica at 64 units, 2026-10-08:
    /// SelectionToolsTests), so typed words come out as tall as the writing.
    static let rowHeightPerSize = 1.0

    /// The text size for handwriting with these lines: as tall as it was written, in whole points
    /// within the Text tool's range.
    static func size(_ rows: [Row]) -> Double? {
        let heights = rows.map(\.box.height).filter { $0 > 0 }.sorted()
        guard !heights.isEmpty else { return nil }
        let points = (heights[heights.count / 2] / rowHeightPerSize * DrawingTexts.pointScale).rounded()
        return TextStyle.units(min(TextStyle.pointRange.upperBound, max(TextStyle.pointRange.lowerBound, points)))
    }

    /// The line height for these lines at this size: as far apart as they were written.
    static func spacing(_ rows: [Row], size: Double) -> Double {
        guard rows.count > 1, size > 0 else { return TextStyle.automaticSpacing }
        let gaps = zip(rows, rows.dropFirst()).map { $1.box.midY - $0.box.midY }.filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return TextStyle.automaticSpacing }
        let spacing = (gaps[gaps.count / 2] / size * 100).rounded() / 100
        return min(DrawingFormat.textSpacings.upperBound, max(1.0, spacing))
    }

    /// The words as a text box keeps them (DrawingTexts.cleaned's tidying), without its cut at the
    /// longest a box holds: so words longer than that are refused rather than cut short.
    static func normalized(_ words: String, join: Bool = false) -> String {
        (join ? joined(words) : words).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How many characters the words come to in a text box (Unicode scalars, as Python counts them).
    static func length(_ words: String, join: Bool = false) -> Int { normalized(words, join: join).unicodeScalars.count }

    /// Whether the words fit one text box (DrawingFormat.maxTextLength): longer, nothing is
    /// converted, so no ink is replaced by words cut short.
    static func fits(_ words: String, join: Bool = false) -> Bool { length(words, join: join) <= DrawingFormat.maxTextLength }

    /// Whether a box stays above the foot of the largest page (`DrawingFormat.maxHeight`): the page grows to take
    /// it, but no further.
    static func fitsOnPage(_ t: DrawingData.Text) -> Bool { Double(DrawingTexts.bounds(t).maxY) <= Double(DrawingFormat.maxHeight) }

    /// The text box to put in the handwriting's place, holding `words` (as read, or as corrected):
    /// nil when there are no words, more than a box holds (`fits`), or no ink. `join` runs the
    /// lines into one paragraph.
    static func textBox(_ words: String, reading: Reading, style: TextStyle, pageWidth: Double, join: Bool = false) -> DrawingData.Text? {
        let text = normalized(words, join: join)
        guard !text.isEmpty, text.unicodeScalars.count <= DrawingFormat.maxTextLength, let ink = reading.ink else { return nil }
        let size = size(reading.rows) ?? style.size
        var t = DrawingData.Text(x: 0, y: 0, width: 0, size: size, color: reading.color ?? style.color, text: text)
        // The Text tool's font and format; plain words in the ink's place, not its box style or list.
        t.font = style.font
        t.bold = style.bold
        t.italic = style.italic
        t.underline = style.underline
        t.strike = style.strike
        t.align = style.align
        t.spacing = join ? TextStyle.automaticSpacing : spacing(reading.rows, size: size)
        let pad = t.padding
        t.x = DrawingFormat.round1(min(max(pad, ink.minX), max(pad, pageWidth - DrawingFormat.leastTextWidth - pad)))
        t.y = DrawingFormat.round1(max(pad, ink.minY))
        var width = max(DrawingFormat.leastTextWidth, ink.maxX - t.x)
        // A typed line longer than the written one widens the box rather than breaking.
        if !join { width = max(width, DrawingTexts.naturalWidth(t) + 2) }
        t.width = DrawingFormat.round1(min(width, max(DrawingFormat.leastTextWidth, pageWidth - t.x - pad)))
        return t
    }

    /// The pen strokes a region holds (most of each inside, the lasso's rule), or every pen stroke
    /// on the page: what Claude's `convertHandwriting` replaces.
    static func handwriting(in d: DrawingData, region: CGRect?) -> [Int] {
        let pen = d.strokes.indices.filter { d.strokes[$0].tool != "marker" }
        guard let region else { return pen }
        let loop = DrawingSelection.rectangle(from: .init(region.minX, region.minY), to: .init(region.maxX, region.maxY))
        let inside = Set(DrawingSelection.selected(d.strokes, loop: loop))
        return pen.filter { inside.contains($0) }
    }

    /// The page with these strokes gone and the text box on it, grown as writing that low grows it
    /// (DrawingFormat.room) so the words are never cut off at its foot; nil when they'd run past
    /// the largest page.
    static func replacing(_ d: DrawingData, strokes gone: [Int], with text: DrawingData.Text) -> DrawingData? {
        guard fitsOnPage(text) else { return nil }
        var out = d
        let drop = Set(gone)
        out.strokes = d.strokes.indices.filter { !drop.contains($0) }.map { d.strokes[$0] }
        out.texts = d.texts + [text]
        out.height = max(d.height, DrawingFormat.room(below: Double(DrawingTexts.bounds(text).maxY), height: d.height))
        return out
    }
}
