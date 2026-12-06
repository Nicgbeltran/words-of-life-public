import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Whole Book's text (lane w1-bookpage): the NASB95 book without chapter breaks, built from the
/// reader's own `ChapterLayout` (not a second text builder), so its words, italics, small capitals,
/// poetry lines, psalm titles and his highlights (and lane inductive's key-word marks, which ride on
/// `ChapterLayout`'s marks) are the reader's. Section headings are left out of the text (their titles
/// stand beside it as paragraph titles), and each chapter's number, which the reader sets large at its
/// first verse, is set small and inline. Each chapter is built once, when a paragraph first needs it.
@MainActor
final class WholeBookText {
    struct Chapter {
        var text: NSAttributedString
        /// Where each verse begins in `text` (verse 1 at 0, its psalm title with it).
        var verseStarts: [Int: Int]
    }

    struct Source {
        var chapter: Library.Chapter
        var marks: [Mark]
        var nasb: NasbChapter?
        var lens: ChapterLensOverlay?
    }

    let book: String
    let fontSize: CGFloat
    let dark: Bool
    let look: ReadingStyle
    private let load: (Int) -> Source?
    private var built: [Int: Chapter] = [:]
    /// Chapters built so far (tests check one is never built twice).
    private(set) var builds = 0
    /// Each paragraph's text as SwiftUI draws it, made once while the page is open (a row's body runs
    /// again on every pass; converting its text each time cost the main actor).
    private var paragraphs: [String: (plain: String, text: AttributedString)] = [:]
    /// Paragraphs converted so far (tests check one is never converted twice).
    private(set) var paragraphBuilds = 0

    init(book: String, fontSize: CGFloat, dark: Bool, look: ReadingStyle = .standard, load: @escaping (Int) -> Source?) {
        self.book = book
        self.fontSize = fontSize
        self.dark = dark
        self.look = look
        self.load = load
    }

    func chapter(_ n: Int) -> Chapter? {
        if let known = built[n] { return known }
        guard let source = load(n) else { return nil }
        let made = Self.make(source, fontSize: fontSize, dark: dark, look: look)
        built[n] = made
        builds += 1
        return made
    }

    /// The text from a verse through a verse, across chapters, with nothing between chapters but the
    /// next chapter's small number.
    func text(from start: BookPlace, through end: BookPlace) -> NSAttributedString {
        let out = NSMutableAttributedString()
        guard start <= end else { return out }
        for n in start.chapter...end.chapter {
            guard let c = chapter(n) else { continue }
            let first = n == start.chapter ? start.verse : 1
            let lo = first <= 1 ? 0 : (c.verseStarts[first] ?? c.text.length)
            let next = n == end.chapter ? c.verseStarts.keys.filter { $0 > end.verse }.min() : nil
            let hi = next.flatMap { c.verseStarts[$0] } ?? c.text.length
            guard hi > lo else { continue }
            out.append(c.text.attributedSubstring(from: NSRange(location: lo, length: hi - lo)))
        }
        // No paragraph break left at the end (a poetry line's): the row ends the paragraph.
        while out.length > 0, out.string.hasSuffix("\n") || out.string.hasSuffix(" ") {
            out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
        }
        return out
    }

    /// One paragraph's text, converted for SwiftUI once and kept.
    func paragraph(from start: BookPlace, through end: BookPlace) -> (plain: String, text: AttributedString) {
        let key = "\(start.label)-\(end.label)"
        if let known = paragraphs[key] { return known }
        let ns = text(from: start, through: end)
        let made = (plain: ns.string, text: Self.swiftUI(ns))
        paragraphs[key] = made
        paragraphBuilds += 1
        return made
    }

    static func make(_ s: Source, fontSize: CGFloat, dark: Bool, look: ReadingStyle) -> Chapter {
        var extras = ChapterExtras()
        extras.nasb = Self.italicsOnly(s.nasb)
        // The reader's Notes switch shows italics and footnote letters together; Whole Book keeps the
        // italics (words the translators supplied) and leaves the letters out (no notes to open here).
        extras.showNotes = true
        extras.showHeadings = false
        extras.lensOverlay = s.lens
        let layout = ChapterLayout(chapter: s.chapter, marks: s.marks.filter { $0.resource == StudyBible.id }, notes: [], fontSize: fontSize, dark: dark,
                                   extras: extras, look: look)
        let text = NSMutableAttributedString(attributedString: layout.text)
        var starts: [Int: Int] = [:]
        var numeral: NSRange?
        text.enumerateAttribute(ChapterLayout.targetKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard case .verse(let n)? = ChapterLayout.target(value), starts[n] == nil else { return }
            starts[n] = range.location
            if n == 1 { numeral = range }
        }
        starts[1] = 0
        // The chapter's number, small and inline (the reader's is large, rising from the line).
        if let numeral {
            text.addAttributes([.font: look.font((fontSize * 0.72).rounded(), bold: true), .baselineOffset: fontSize * 0.18,
                                .foregroundColor: Theme.platformRubric, .kern: 0], range: numeral)
        }
        return Chapter(text: text, verseStarts: starts)
    }

    /// NASB95's extras with every translators' note taken out (verses' and titles'), italics, headings
    /// and poetry lines kept.
    static func italicsOnly(_ nasb: NasbChapter?) -> NasbChapter? {
        guard var nasb else { return nil }
        for (n, v) in nasb.verses { nasb.verses[n] = NasbVerse(italics: v.italics, notes: []) }
        nasb.headings = nasb.headings.map { var h = $0; h.notes = []; return h }
        return nasb
    }

    /// Whether the paragraph titles stand beside the text: a column of at least 140 points, from the
    /// width the page is offered (never a size measured of the text).
    static let besideMinimum: CGFloat = 140
    static func titleColumn(offered width: CGFloat) -> CGFloat? {
        let column = min(200, (width * 0.24).rounded())
        return column >= besideMinimum && width - column >= 320 ? column : nil
    }

    /// The text as SwiftUI draws it: fonts, colours, highlights, underlines, kerning and offsets kept;
    /// the reader's targets and paragraph styles left behind (Whole Book is read-only).
    static func platformColor(_ c: PlatformColor) -> Color {
        #if os(macOS)
        Color(nsColor: c)
        #else
        Color(uiColor: c)
        #endif
    }

    static func swiftUI(_ ns: NSAttributedString) -> AttributedString {
        var out = AttributedString()
        ns.enumerateAttributes(in: NSRange(location: 0, length: ns.length)) { attrs, range, _ in
            var piece = AttributedString(ns.attributedSubstring(from: range).string)
            if let font = attrs[.font] as? PlatformFont { piece.swiftUI.font = Font(font as CTFont) }
            if let color = attrs[.foregroundColor] as? PlatformColor { piece.swiftUI.foregroundColor = platformColor(color) }
            if let color = attrs[.backgroundColor] as? PlatformColor { piece.swiftUI.backgroundColor = platformColor(color) }
            if let kern = attrs[.kern] as? CGFloat { piece.swiftUI.kern = kern } else if let kern = attrs[.kern] as? NSNumber { piece.swiftUI.kern = CGFloat(kern.doubleValue) }
            if let offset = attrs[.baselineOffset] as? CGFloat { piece.swiftUI.baselineOffset = offset } else if let o = attrs[.baselineOffset] as? NSNumber { piece.swiftUI.baselineOffset = CGFloat(o.doubleValue) }
            if let style = attrs[.underlineStyle] as? Int, style != 0 {
                let color = (attrs[.underlineColor] as? PlatformColor).map { platformColor($0) }
                piece.swiftUI.underlineStyle = Text.LineStyle(pattern: style & NSUnderlineStyle.patternDot.rawValue != 0 ? .dot : .solid, color: color)
            }
            if let style = attrs[.strikethroughStyle] as? Int, style != 0 { piece.swiftUI.strikethroughStyle = .single }
            out += piece
        }
        return out
    }
}
