import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What Copy and a drag out of the reader carry: the words as plain text, and for the Bible's
/// verses the same again in the forms other apps keep more of (ScriptureCopy).
struct CopiedText: Equatable {
    var plain: String
    /// For a note (LiveNoteEditor pastes it in place of `plain`): NASB's italics as the note's own `*…*`.
    var markup: String? = nil
    /// For Pages, Mail, Notes and Word.
    var rtf: Data? = nil
    /// For Google Docs and other pages in a browser.
    var html: String? = nil

    /// The app's own pasteboard type for `markup`, so only a note takes it.
    static let markupType = AppIdentity.noteMarkupPasteboardType

    #if os(macOS)
    /// Puts every form on the pasteboard, as one item.
    @discardableResult
    func write(to board: NSPasteboard = .general) -> Bool {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(plain, forType: .string)
        if let markup { item.setString(markup, forType: NSPasteboard.PasteboardType(Self.markupType)) }
        if let rtf { item.setData(rtf, forType: .rtf) }
        if let html { item.setString(html, forType: .html) }
        return board.writeObjects([item])
    }

    /// The note markup on the pasteboard, when the words there were copied from the reader.
    static func markup(on board: NSPasteboard = .general) -> String? {
        board.string(forType: NSPasteboard.PasteboardType(markupType))
    }
    #else
    func write(to board: UIPasteboard = .general) {
        board.items = [representations]
    }

    var representations: [String: Any] {
        var item: [String: Any] = [UTType.utf8PlainText.identifier: plain]
        if let markup { item[Self.markupType] = Data(markup.utf8) }
        if let rtf { item[UTType.rtf.identifier] = rtf }
        if let html { item[UTType.html.identifier] = Data(html.utf8) }
        return item
    }

    /// For a drag: the same forms, the plain text first.
    func itemProvider() -> NSItemProvider {
        let provider = NSItemProvider(object: plain as NSString)
        var extra: [(String, Data)] = []
        if let rtf { extra.append((UTType.rtf.identifier, rtf)) }
        if let html { extra.append((UTType.html.identifier, Data(html.utf8))) }
        if let markup { extra.append((Self.markupType, Data(markup.utf8))) }
        for (type, data) in extra {
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: type == Self.markupType ? .ownProcess : .all) { done in
                done(data, nil)
                return nil
            }
        }
        return provider
    }

    static func markup(on board: UIPasteboard = .general) -> String? {
        // Checking the types first doesn't read another app's pasteboard (no paste prompt).
        guard board.contains(pasteboardTypes: [markupType]), let data = board.data(forPasteboardType: markupType) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    #endif
}

/// Verses copied with everything the reader shows in them (the author, 2026-10-07: "keep ALL of the
/// text"): each verse's number, NASB's footnote letters where they stand and the notes they point
/// to, its italics (words the translators supplied), the headings inside the passage and a psalm's
/// title, then the reference. The reference line is the one NoteMentions reads, so a note the
/// verses are pasted into still shows at them. Footnote letters, italics and headings follow
/// Reader options, as on the page. Each verse is a line of its own, as the copy always was.
///
/// Plain text raises the numbers and letters with Unicode's superscript characters (¹⁶, ᵃ), so
/// they stay above the words in Messages or a note, and they aren't digits a reference could be
/// read from. RTF and HTML raise them properly and keep the italics and bold headings.
enum ScriptureCopy {
    enum Inline: Equatable {
        case number(Int)
        case text(String, italic: Bool)
        case letter(String)
    }

    enum Line: Equatable {
        case heading(NasbHeading.Kind, [Inline])
        case verse([Inline])
    }

    struct Footnote: Equatable {
        var letter: String
        /// "3:16", or "Title" for a psalm's title.
        var place: String
        /// As NASB's notes are kept: `*…*` round their italic words.
        var text: String
    }

    struct Passage: Equatable {
        var lines: [Line]
        var footnotes: [Footnote]
        /// "John 3:16–17 (NASB95)".
        var reference: String
    }

    /// The anchor's words in `chapter` with what the reader shows in them. `notes`: footnote
    /// letters and italics; `headings`: section headings, Psalm 119's stanzas and the Psalter's
    /// books (a psalm's title always comes, its letters only with `notes`). A heading before the
    /// first verse comes when the copy starts at that verse's start. Nil for a book's words, or
    /// when a verse is missing in the source.
    static func passage(_ anchor: Anchor, in chapter: Library.Chapter, nasb: NasbChapter?, notes: Bool, headings: Bool) -> Passage? {
        guard anchor.isScripture, anchor.book == chapter.book, anchor.chapter == chapter.chapter, anchor.start <= anchor.end else { return nil }
        let shown = (nasb?.headings ?? []).filter { $0.kind == .title || headings }
        var lines: [Line] = [], footnotes: [Footnote] = []

        func heading(_ h: NasbHeading) {
            let words = h.text as NSString
            var line: [Inline] = []
            for piece in NasbPieces.pieces(length: words.length, italics: h.italics, notes: notes ? h.notes : []) {
                switch piece {
                case .text(let r, let italic):
                    line.append(.text(words.substring(with: NSRange(location: r.lowerBound, length: r.count)), italic: italic))
                case .note(let n):
                    line.append(.letter(n.letter))
                    footnotes.append(Footnote(letter: n.letter, place: "Title", text: n.text))
                case .heading, .line: break
                }
            }
            lines.append(.heading(h.kind, merged(line)))
        }

        let verses = chapter.verses.filter { (anchor.start...anchor.end).contains($0.number) }
        guard verses.count == anchor.end - anchor.start + 1, !verses.contains(where: \.missing) else { return nil }
        for verse in verses {
            let words = verse.text as NSString
            let length = words.length
            let from = verse.number == anchor.start ? min(anchor.startOffset, length) : 0
            let to = verse.number == anchor.end ? min(anchor.endOffset, length) : length
            if from == 0 { for h in shown where h.verse == verse.number && h.at == 0 { heading(h) } }
            let own = notes ? nasb?.verses[verse.number] : nil
            // A letter stands before the word at its offset: it comes with that word, and one at
            // the verse's end with the verse's last word.
            let letters = (own?.notes ?? []).filter { n in
                let at = min(n.offset, length)
                return at >= from && (at < to || at == length && to == length)
            }
            let inside = shown.filter { $0.verse == verse.number && $0.at > 0 && $0.at >= from && $0.at < to }
            var line: [Inline] = from == 0 ? [.number(verse.number)] : []
            for piece in NasbPieces.pieces(length: length, italics: own?.italics ?? [], notes: letters, headings: inside) {
                switch piece {
                case .text(let r, let italic):
                    let lower = max(r.lowerBound, from), upper = min(r.upperBound, to)
                    if lower < upper { line.append(.text(words.substring(with: NSRange(location: lower, length: upper - lower)), italic: italic)) }
                case .note(let n):
                    line.append(.letter(n.letter))
                    footnotes.append(Footnote(letter: n.letter, place: "\(chapter.chapter):\(verse.number)", text: n.text))
                case .line:
                    break  // Copy gives a verse's words as one line, poetry or not (lane Data honest)
                case .heading(let h):
                    // A section NASB begins mid-verse (Genesis 35:22): the verse goes on under it.
                    if !line.isEmpty { lines.append(.verse(merged(line))) }
                    line = []
                    heading(h)
                }
            }
            if !line.isEmpty { lines.append(.verse(merged(line))) }
        }
        guard lines.contains(where: { if case .verse = $0 { true } else { false } }) else { return nil }
        return Passage(lines: lines.map(trimmed), footnotes: footnotes, reference: anchor.reference + " (\(StudyBible.id))")
    }

    /// Every form of the passage, for the pasteboard.
    static func copied(_ p: Passage) -> CopiedText {
        let rich = attributed(p)
        let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return CopiedText(plain: text(p, markup: false), markup: text(p, markup: true), rtf: rtf, html: html(p))
    }

    // MARK: Plain text and a note's markup

    /// The verses line by line, the reference under them, then the footnotes after a blank line.
    /// `markup`: NASB's italics as `*…*` and section headings as `**…**`, as a note keeps them;
    /// otherwise no markers at all.
    static func text(_ p: Passage, markup: Bool) -> String {
        func inline(_ piece: Inline) -> String {
            switch piece {
            case .number(let n): return superscript(String(n)) + " "
            case .letter(let l): return superscript(l)
            case .text(let s, let italic): return italic && markup ? emphasized(s) : s
            }
        }
        var out = p.lines.map { line -> String in
            switch line {
            case .verse(let pieces): return pieces.map(inline).joined()
            case .heading(let kind, let pieces):
                let words = pieces.map(inline).joined()
                return markup && kind == .section ? "**" + words + "**" : words
            }
        }.joined(separator: "\n")
        out += "\n" + p.reference
        if !p.footnotes.isEmpty {
            out += "\n\n" + p.footnotes.map { f in
                superscript(f.letter) + " " + f.place + " " + (markup ? f.text : f.text.replacingOccurrences(of: "*", with: ""))
            }.joined(separator: "\n")
        }
        return out
    }

    /// Digits and lowercase letters raised. Unicode has no superscript q that a font draws, so it
    /// borrows the Canadian syllabic that looks like one (as Wikipedia does); anything else stays.
    static func superscript(_ s: String) -> String {
        String(s.map { superscripts[$0] ?? $0 })
    }

    private static let superscripts: [Character: Character] = {
        let plain = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        let raised = Array("⁰¹²³⁴⁵⁶⁷⁸⁹ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖᑫʳˢᵗᵘᵛʷˣʸᶻ")
        return Dictionary(uniqueKeysWithValues: zip(plain, raised))
    }()

    /// `*…*` round the words, leaving any space at either end outside (`* word*` isn't italic).
    static func emphasized(_ s: String) -> String {
        let core = s.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty, let range = s.range(of: core) else { return s }
        return String(s[..<range.lowerBound]) + "*" + core + "*" + String(s[range.upperBound...])
    }

    // MARK: Rich text and HTML

    /// For RTF: a printed page's look, in Charter (the reader's own face) where the system has it.
    static func attributed(_ p: Passage, size: CGFloat = 12) -> NSAttributedString {
        func font(_ name: String, _ size: CGFloat, bold: Bool = false) -> PlatformFont {
            PlatformFont(name: name, size: size) ?? (bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size))
        }
        let roman = font("Charter-Roman", size), italic = font("Charter-Italic", size), bold = font("Charter-Bold", size, bold: true)
        let small = font("Charter-Roman", (size * 0.62).rounded()), smallBold = font("Charter-Bold", (size * 0.62).rounded(), bold: true)
        let raise = size * 0.36
        let plainStyle = NSMutableParagraphStyle()
        plainStyle.paragraphSpacing = size * 0.35
        let headingStyle = NSMutableParagraphStyle()
        headingStyle.paragraphSpacingBefore = size * 0.5
        headingStyle.paragraphSpacing = size * 0.3

        let out = NSMutableAttributedString()
        func add(_ s: String, _ f: PlatformFont, raised: Bool = false) {
            var attributes: [NSAttributedString.Key: Any] = [.font: f]
            if raised { attributes[.baselineOffset] = raise }
            out.append(NSAttributedString(string: s, attributes: attributes))
        }
        func pieces(_ line: [Inline], textFont: PlatformFont, italicFont: PlatformFont) {
            for piece in line {
                switch piece {
                case .number(let n):
                    add(String(n), smallBold, raised: true)
                    add("\u{00a0}", textFont)
                case .letter(let l): add(l, small, raised: true)
                case .text(let s, let isItalic): add(s, isItalic ? italicFont : textFont)
                }
            }
        }
        func paragraph(_ style: NSParagraphStyle, _ body: () -> Void) {
            let start = out.length
            body()
            add("\n", roman)
            out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: out.length - start))
        }
        for line in p.lines {
            switch line {
            case .verse(let line): paragraph(plainStyle) { pieces(line, textFont: roman, italicFont: italic) }
            case .heading(.title, let line):
                let titleFont = font("Charter-Roman", (size * 0.9).rounded()), titleItalic = font("Charter-Italic", (size * 0.9).rounded())
                paragraph(plainStyle) { pieces(line, textFont: titleFont, italicFont: titleItalic) }
            case .heading(_, let line): paragraph(headingStyle) { pieces(line, textFont: bold, italicFont: bold) }
            }
        }
        paragraph(plainStyle) { add(p.reference, roman) }
        if !p.footnotes.isEmpty {
            let noteSize = (size * 0.85).rounded()
            let noteFont = font("Charter-Roman", noteSize), noteItalic = font("Charter-Italic", noteSize)
            let first = NSMutableParagraphStyle()
            first.paragraphSpacingBefore = size * 0.6
            for (i, f) in p.footnotes.enumerated() {
                paragraph(i == 0 ? first : plainStyle) {
                    add(f.letter, small, raised: true)
                    add(" " + f.place + " ", noteFont)
                    for (words, isItalic) in starred(f.text) { add(words, isItalic ? noteItalic : noteFont) }
                }
            }
        }
        // No newline after the last paragraph.
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }

    /// For HTML: the same page, raised numbers and letters as <sup>.
    static func html(_ p: Passage) -> String {
        func inline(_ piece: Inline) -> String {
            switch piece {
            case .number(let n): return "<sup><b>\(n)</b></sup>&nbsp;"
            case .letter(let l): return "<sup>\(escaped(l))</sup>"
            case .text(let s, let italic): return italic ? "<i>\(escaped(s))</i>" : escaped(s)
            }
        }
        let gap = "margin:0 0 0.35em 0"
        var body = p.lines.map { line -> String in
            switch line {
            case .verse(let pieces): return "<p style=\"\(gap)\">" + pieces.map(inline).joined() + "</p>"
            case .heading(.title, let pieces): return "<p style=\"\(gap)\"><small>" + pieces.map(inline).joined() + "</small></p>"
            case .heading(_, let pieces): return "<p style=\"margin:0.6em 0 0.3em 0\"><b>" + pieces.map(inline).joined() + "</b></p>"
            }
        }
        body.append("<p style=\"\(gap)\">\(escaped(p.reference))</p>")
        for (i, f) in p.footnotes.enumerated() {
            let words = starred(f.text).map { $0.italic ? "<i>\(escaped($0.words))</i>" : escaped($0.words) }.joined()
            body.append("<p style=\"margin:\(i == 0 ? "0.8em" : "0") 0 0.2em 0;font-size:0.85em\"><sup>\(escaped(f.letter))</sup> \(escaped(f.place)) \(words)</p>")
        }
        return "<meta charset=\"utf-8\"><div style=\"font-family:Charter,Georgia,serif\">" + body.joined() + "</div>"
    }

    static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// A footnote's words split at its `*…*`, the starred runs italic.
    static func starred(_ s: String) -> [(words: String, italic: Bool)] {
        s.components(separatedBy: "*").enumerated().compactMap { i, words in
            words.isEmpty ? nil : (words, i % 2 == 1)
        }
    }

    // MARK: Tidying

    /// Next runs of the same kind made one, so two italic runs side by side are one `*…*`.
    private static func merged(_ line: [Inline]) -> [Inline] {
        var out: [Inline] = []
        for piece in line {
            if case .text(let s, let italic) = piece, case .text(let before, let wasItalic)? = out.last, italic == wasItalic {
                out[out.count - 1] = .text(before + s, italic: italic)
            } else {
                out.append(piece)
            }
        }
        return out
    }

    /// No space left at a line's start (words copied from mid-verse) or end.
    private static func trimmed(_ line: Line) -> Line {
        func trim(_ pieces: [Inline]) -> [Inline] {
            var pieces = pieces
            if case .text(let s, let italic)? = pieces.first {
                let t = String(s.drop(while: \.isWhitespace))
                if t.isEmpty { pieces.removeFirst() } else { pieces[0] = .text(t, italic: italic) }
            }
            if case .text(let s, let italic)? = pieces.last {
                var t = s
                while t.last?.isWhitespace == true { t.removeLast() }
                if t.isEmpty { pieces.removeLast() } else { pieces[pieces.count - 1] = .text(t, italic: italic) }
            }
            return pieces
        }
        switch line {
        case .verse(let pieces): return .verse(trim(pieces))
        case .heading(let kind, let pieces): return .heading(kind, trim(pieces))
        }
    }
}
