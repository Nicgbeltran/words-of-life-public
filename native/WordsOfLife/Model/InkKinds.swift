import CoreGraphics
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Ink on the Bible's words, as drawn (the author, 2026-10-17: "it just auto-shapes things? I hate
// that. Don't fix that. Remove that."). The Pencil writes on the chapter with no mode, and every go
// is kept exactly as written, tied to the word nearest its middle (decision 59's free ink): it moves
// and scales with that word when the text reflows, and nothing is ever redrawn by rule.
//
// From 0.77.0 to 0.81.0 a level stroke under words or a ring round them was recognised as an
// underline or a loop (Written on the Page's step 1, after Microsoft's reflow work) and drawn by rule
// as a ruled line or an oval round each line's part of its words (from 0.79.0 only where those words
// weren't on one line). That's gone (decision 106): no stroke is recognised, and the underlines and
// loops kept then are drawn from their own strokes too. Their records keep their kind and their words, for what's counted on
// the page ("1 underline · 1 circle") and for older archives.
//
// The highlighter tool isn't ink: its stroke finds the words it crossed (`TextLayout.crossed`) and
// they become a real highlight through the app's highlight path.

/// What a mark on the words was kept as. Every new mark is free ink; underlines and loops are only
/// the records kept as such before 0.81.1, drawn as written like the rest.
enum InkKind: String, Codable, CaseIterable, Sendable {
    case free, underline, loop

    /// A stored kind; an older record (or an unknown kind from a newer app) is free ink.
    init(stored: String?) { self = stored.flatMap(InkKind.init(rawValue:)) ?? .free }
}

/// Words of the chapter by verse: from `start` at `startOffset` to `end` at `endOffset` (UTF-16
/// offsets in each verse's text), as an anchor holds them.
struct InkSpan: Equatable, Hashable, Sendable {
    var start: Int
    var end: Int
    var startOffset: Int
    var endOffset: Int
}

enum InkKinds {
    /// A tap of the Pencil (less than this across, in points) is no mark.
    static let tap: CGFloat = 3

    static func size(_ stroke: [CGPoint]) -> CGFloat {
        let xs = stroke.map(\.x), ys = stroke.map(\.y)
        return hypot((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    // MARK: The words, as TextKit 1 lays them out

    /// A chapter's text as the reader's text view lays it out (TextKit 1, the Mac's and the iPad's),
    /// in the view's points: `origin` is the text container's top left in the view.
    @MainActor
    struct TextLayout {
        let manager: NSLayoutManager
        let container: NSTextContainer
        let origin: CGPoint

        /// One line of the text: its glyphs, its used rect and its baseline, in the view's points.
        struct Line { var glyphs: NSRange; var rect: CGRect; var baseline: CGFloat }
        /// A word on a line: its characters and where its glyphs are.
        struct Word { var range: NSRange; var rect: CGRect }
        /// A range's part on one line.
        struct Part: Equatable { var minX: CGFloat; var maxX: CGFloat; var baseline: CGFloat }

        private var string: NSString { (manager.textStorage?.string ?? "") as NSString }

        /// The lines touching a rect of the view.
        func lines(in rect: CGRect) -> [Line] {
            manager.ensureLayout(for: container)
            let glyphs = manager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
            guard glyphs.length > 0 else { return [] }
            var lines: [Line] = []
            manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, used, _, range, _ in
                lines.append(Line(glyphs: range, rect: used.offsetBy(dx: origin.x, dy: origin.y), baseline: baseline(fragment, range)))
            }
            return lines
        }

        /// A line's baseline: its glyphs' lowest place (verse numbers and footnote letters sit
        /// raised above it, so the first glyph's place could be one of theirs).
        private func baseline(_ fragment: CGRect, _ glyphs: NSRange) -> CGFloat {
            var low: CGFloat = 0
            for g in glyphs.location..<NSMaxRange(glyphs) { low = max(low, manager.location(forGlyphAt: g).y) }
            return fragment.minY + low + origin.y
        }

        static func isWord(_ unit: unichar) -> Bool {
            guard let s = Unicode.Scalar(unit) else { return true }  // half of a pair: a letter outside the BMP
            return CharacterSet.alphanumerics.contains(s) || s == "'" || s == "’"
        }

        /// The words on a line, in order.
        func words(on line: Line) -> [Word] {
            let chars = manager.characterRange(forGlyphRange: line.glyphs, actualGlyphRange: nil)
            let s = string
            var words: [Word] = []
            var i = chars.location
            while i < NSMaxRange(chars) {
                guard Self.isWord(s.character(at: i)) else { i += 1; continue }
                var j = i + 1
                while j < NSMaxRange(chars), Self.isWord(s.character(at: j)) { j += 1 }
                let range = NSRange(location: i, length: j - i)
                words.append(Word(range: range, rect: rect(of: range)))
                i = j
            }
            return words
        }

        /// Where some characters are, in the view: the rects a selection of them would fill.
        /// (`boundingRect(forGlyphRange:)` overstates the widths on a line with the chapter's large
        /// numeral, each word reaching into the next: checked 2026-10-15.)
        func rect(of chars: NSRange) -> CGRect {
            let glyphs = manager.glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
            var union = CGRect.null
            manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                            in: container) { r, _ in union = union.union(r) }
            if union.isNull { union = manager.boundingRect(forGlyphRange: glyphs, in: container) }
            return union.offsetBy(dx: origin.x, dy: origin.y)
        }

        /// The words a level span covers: each at least half covered, or else the one most covered
        /// (a short line under part of a long word); from the first of them to the end of the last.
        static func covered(_ words: [Word], from x0: CGFloat, to x1: CGFloat) -> NSRange? {
            let cover = words.map { w -> CGFloat in
                let overlap = min(x1, w.rect.maxX) - max(x0, w.rect.minX)
                return w.rect.width > 0 ? max(0, overlap) / w.rect.width : 0
            }
            var picked = words.indices.filter { cover[$0] >= 0.5 }
            if picked.isEmpty, let best = words.indices.max(by: { cover[$0] < cover[$1] }), cover[best] > 0.15 { picked = [best] }
            guard let a = picked.first, let b = picked.last else { return nil }
            return NSRange(location: words[a].range.location, length: NSMaxRange(words[b].range) - words[a].range.location)
        }

        /// The words a highlighter's strokes crossed: on each line whose letters a stroke passed
        /// through, the words it spans; from the first of them to the end of the last.
        func crossed(by strokes: [[CGPoint]], em: CGFloat) -> NSRange? {
            let all = strokes.flatMap { $0 }
            guard !all.isEmpty else { return nil }
            let xs = all.map(\.x), ys = all.map(\.y)
            let box = CGRect(x: (xs.min() ?? 0) - em, y: (ys.min() ?? 0) - em, width: (xs.max() ?? 0) - (xs.min() ?? 0) + 2 * em,
                             height: (ys.max() ?? 0) - (ys.min() ?? 0) + 2 * em)
            var low = Int.max, high = Int.min
            for line in lines(in: box) {
                let through = all.filter { $0.y >= line.baseline - 0.9 * em && $0.y <= line.baseline + 0.3 * em }
                guard let x0 = through.map(\.x).min(), let x1 = through.map(\.x).max(),
                      let range = Self.covered(words(on: line), from: x0, to: x1) else { continue }
                low = min(low, range.location)
                high = max(high, NSMaxRange(range))
            }
            return high > low ? NSRange(location: low, length: high - low) : nil
        }

        /// A range's part on each line it runs over, without the spaces at either end.
        func parts(of chars: NSRange) -> [Part] {
            manager.ensureLayout(for: container)
            let s = string
            guard chars.length > 0, NSMaxRange(chars) <= s.length else { return [] }
            let glyphs = manager.glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
            var parts: [Part] = []
            manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, line, _ in
                let here = NSIntersectionRange(line, glyphs)
                guard here.length > 0 else { return }
                var c = manager.characterRange(forGlyphRange: here, actualGlyphRange: nil)
                let blank = CharacterSet.whitespacesAndNewlines
                func isBlank(_ i: Int) -> Bool { Unicode.Scalar(s.character(at: i)).map(blank.contains) ?? false }
                while c.length > 0, isBlank(c.location) { c = NSRange(location: c.location + 1, length: c.length - 1) }
                while c.length > 0, isBlank(NSMaxRange(c) - 1) { c.length -= 1 }
                guard c.length > 0 else { return }
                let r = rect(of: c)
                parts.append(Part(minX: r.minX, maxX: r.maxX, baseline: baseline(fragment, line)))
            }
            return parts
        }
    }
}
