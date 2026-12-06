import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A book's page laid out like a chapter (ChapterLayout), each paragraph standing where a verse
/// does, so the reader's text view selects exact words, draws highlights and notes, and reports
/// the paragraph at the top just as it does for Scripture. Headings, list bullets, a commentary
/// entry's verses and the pen on noted paragraphs are outside the paragraphs' words; Scripture
/// references are targets (a click goes there), and on the Mac show their verses on hover.
extension ChapterLayout {
    /// `marks` and `notes` come with their words as the page now has them (Reading.locate).
    /// `look`: the typeface and spacing chosen in Reader options, as the Bible's (ReadingLook.swift).
    /// `books`: the Bible's, for the references the page's own links don't have ("v. 5" against the
    /// paragraph's passage, "Rom 8:28a", "John 3:16 ESV": References.scan). `preview` isn't drawn as a
    /// tooltip any more: a reference's preview is PassagePreview, on hover (ChapterTextView).
    /// `room`: the room opened after each paragraph for writing under it, in points (lane Pen on books;
    /// a saved height, never measured), as the Bible's verses have it.
    init(page: Reading.Page, marks: [(mark: Mark, anchor: Anchor)], notes: [Anchor], fontSize: CGFloat, dark: Bool,
         look: ReadingStyle = .standard, room: [Int: CGFloat] = [:], current: Int? = nil, pictures: (String) -> PlatformImage? = { _ in nil },
         books: [(name: String, chapters: Int)] = [], preview: (PassageRef) -> String? = { _ in nil }) {
        // A commentary's words in the notes' face, as a study Bible's notes are; books in the text's.
        anchorChapter = page.asChapter
        let commentary = page.id.book.kind == .commentary
        let greekPage = OpenLibrary.isGreek(page.paragraphs.filter {
            if case .verse = $0.kind { return true }
            if case .text = $0.kind { return true }
            return false
        }.map(\.text).joined(separator: " "))
        let usual = commentary ? look.notesFont(fontSize) : look.font(fontSize)
        let serif = greekPage ? PlatformFont(name: "Palatino", size: fontSize) ?? usual : usual
        let italic = greekPage ? PlatformFont(name: "Palatino-Italic", size: fontSize) ?? serif
            : commentary ? look.notesFont(fontSize, italic: true) : look.font(fontSize, italic: true)
        let bold = greekPage ? PlatformFont(name: "Palatino-Bold", size: fontSize) ?? serif
            : commentary ? look.notesFont(fontSize, bold: true) : look.font(fontSize, bold: true)
        let palette = ReadingPalette.of(dark: dark)
        let ink = palette.platform(palette.ink)
        // The body's size, whatever the first paragraph is (a heading, a note): rooms are opened in it.
        bodyEm = serif.pointSize
        let muted = palette.platform(palette.muted)
        // The binding's accent, taken when drawn: an open book redraws in a new binding, its layout
        // kept (lane Binding; Codex, binding-b1-r1).
        let green = Theme.platformAccent
        let link = palette.platform(palette.link)

        func style(_ build: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
            let s = NSMutableParagraphStyle()
            // Prose a little closer than verses: a book's paragraphs are longer.
            s.lineSpacing = fontSize * (look.spacing.lineHeight - 1.2) * 0.9
            s.paragraphSpacing = fontSize * 0.7
            build(s)
            return s
        }
        let body = style { _ in }
        let quote = style { $0.headIndent = fontSize * 1.4; $0.firstLineHeadIndent = fontSize * 1.4; $0.paragraphSpacing = fontSize * 0.4 }
        let label = style { $0.paragraphSpacingBefore = fontSize * 0.5; $0.paragraphSpacing = fontSize * 0.15 }

        // How many notes take in each paragraph, for the pen before it.
        var noted: [Int: Int] = [:]
        for note in notes where note.start <= note.end {
            for n in note.start...note.end { noted[n, default: 0] += 1 }
        }

        for (i, p) in page.paragraphs.enumerated() {
            let n = i + 1
            if case .picture(let path) = p.kind {
                // A figure of its own, as wide as it is up to the text's width; no words to select.
                guard let image = pictures(path) else { continue }
                let attachment = NSTextAttachment()
                attachment.image = image
                let most = fontSize * 30, scale = min(1, most / max(1, image.size.width))
                attachment.bounds = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
                let centred = style { $0.alignment = .center; $0.paragraphSpacing = fontSize * 0.9 }
                let picture = NSMutableAttributedString(attachment: attachment)
                picture.addAttribute(.paragraphStyle, value: centred, range: NSRange(location: 0, length: picture.length))
                text.append(picture)
                text.append(NSAttributedString(string: "\n", attributes: [.font: serif, .paragraphStyle: centred]))
                continue
            }
            var font = serif, color = ink, paragraph = body
            switch p.kind {
            case .heading(let level):
                let scale: CGFloat = level <= 1 ? 1.3 : level == 2 ? 1.12 : level == 3 ? 1.0 : 0.92
                font = look.font((fontSize * scale).rounded(), bold: true)
                paragraph = style { $0.paragraphSpacingBefore = fontSize * 1.0; $0.paragraphSpacing = fontSize * 0.4 }
            case .quote:
                paragraph = quote
                color = palette.platform(palette.softInk)
            case .item(let depth):
                let indent = fontSize * (1.3 + CGFloat(depth) * 1.2)
                paragraph = style { $0.headIndent = indent; $0.firstLineHeadIndent = indent - fontSize * 0.9; $0.paragraphSpacing = fontSize * 0.3
                    $0.tabStops = [NSTextTab(textAlignment: .left, location: indent)]; $0.defaultTabInterval = indent }
            case .note:
                font = look.notesFont((fontSize * 0.82).rounded())
                color = muted
                paragraph = style { $0.headIndent = fontSize; $0.firstLineHeadIndent = fontSize }
            case .label:
                font = look.notesFont(max(ReaderType.least(11, fontSize), (fontSize * 0.66).rounded()), bold: true)
                color = green
                paragraph = label
            case .text, .picture, .verse:
                break
            }
            func appendPen() {
                guard let count = noted[n] else { return }
                var pen: [NSAttributedString.Key: Any] = [
                    .font: PlatformFont.systemFont(ofSize: fontSize * 0.6, weight: .semibold), .foregroundColor: green,
                    .baselineOffset: fontSize * 0.3, .paragraphStyle: paragraph, Self.targetKey: ref(.notes(n)),
                ]
                #if os(macOS)
                pen[.cursor] = NSCursor.pointingHand
                pen[.toolTip] = count == 1 ? "Your note here" : "Your \(count) notes here"
                #endif
                text.append(NSAttributedString(string: "✎" + (count > 1 ? "\(count)" : "") + "\u{00a0}", attributes: pen))
            }
            if case .verse = p.kind {} else { appendPen() }
            if case .item = p.kind {
                text.append(NSAttributedString(string: "•\t", attributes: [.font: serif, .foregroundColor: muted, .paragraphStyle: paragraph]))
            }
            if case .verse(let number, let own, let heading) = p.kind {
                // A book outside the 66: any heading, then the verse's number (the text's own where it
                // differs) before its words, none of it part of them; a line break, not a new
                // paragraph, so the paragraph stays the verse's.
                if let heading {
                    let head = look.notesFont(max(ReaderType.least(11, fontSize), (fontSize * 0.7).rounded()), bold: true)
                    text.append(NSAttributedString(string: heading.replacingOccurrences(of: "\n", with: "\u{2028}") + "\u{2028}",
                                                   attributes: [.font: head, .foregroundColor: muted, .paragraphStyle: paragraph]))
                }
                appendPen()
                let small = PlatformFont.systemFont(ofSize: max(ReaderType.least(9, fontSize), fontSize * 0.62), weight: .semibold)
                text.append(NSAttributedString(string: "\(number)\u{00a0}", attributes: [.font: small, .foregroundColor: green,
                                                                                     .baselineOffset: fontSize * 0.3, .paragraphStyle: paragraph]))
                if let own {
                    text.append(NSAttributedString(string: "[\(own)]\u{00a0}", attributes: [.font: small, .foregroundColor: muted,
                                                                                         .baselineOffset: fontSize * 0.3, .paragraphStyle: paragraph]))
                }
                if p.text.isEmpty {
                    text.append(NSAttributedString(string: "Not in this text", attributes: [.font: look.notesFont((fontSize * 0.82).rounded()),
                                                                                         .foregroundColor: muted, .paragraphStyle: paragraph]))
                }
            }
            let start = text.length
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if case .label = p.kind {
                attributes[.kern] = 0.6
                if let on = p.on {
                    attributes[Self.targetKey] = ref(.passage(on))
                    #if os(macOS)
                    attributes[.cursor] = NSCursor.pointingHand
                    #endif
                }
            }
            text.append(NSAttributedString(string: p.text, attributes: attributes))
            let length = p.text.utf16Length
            if case .text = p.kind, n == current { text.addAttribute(.backgroundColor, value: green.withAlphaComponent(0.08), range: NSRange(location: start, length: length)) }
            if case .verse = p.kind, n == current { text.addAttribute(.backgroundColor, value: green.withAlphaComponent(0.08), range: NSRange(location: start, length: length)) }
            for r in p.italics where NSMaxRange(r) <= length {
                text.addAttribute(.font, value: font == serif ? italic : font, range: NSRange(location: start + r.location, length: r.length))
            }
            for r in p.bold where NSMaxRange(r) <= length {
                text.addAttribute(.font, value: font == serif ? bold : font, range: NSRange(location: start + r.location, length: r.length))
            }
            // The page's links, and the references the page's reading didn't make links (References.scan
            // with the paragraph's passage for "v. 5"), each a target the text view previews and follows.
            var refs = p.refs.filter { NSMaxRange($0.range) <= length }
            var isLabel = false
            if case .label = p.kind { isLabel = true }
            if !books.isEmpty, !isLabel {
                for found in PassageLinks.found(in: p.text, books: books, context: p.on ?? page.on)
                where !refs.contains(where: { NSIntersectionRange($0.range, found.range).length > 0 }) {
                    refs.append(Reading.Link(range: found.range, passage: found.passage))
                }
            }
            for r in refs {
                let range = NSRange(location: start + r.range.location, length: r.range.length)
                text.addAttribute(Self.targetKey, value: ref(.passage(r.passage)), range: range)
                text.addAttribute(.foregroundColor, value: link, range: range)
                #if os(macOS)
                text.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
                #endif
            }
            // Its links out to web pages (lane listen-links), drawn as a reference is; the reader opens them.
            for w in p.webs where NSMaxRange(w.range) <= length {
                let range = NSRange(location: start + w.range.location, length: w.range.length)
                text.addAttribute(Self.targetKey, value: ref(.web(w.url)), range: range)
                text.addAttribute(.foregroundColor, value: link, range: range)
                #if os(macOS)
                text.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
                #endif
            }
            verseSegments[n] = [Segment(offset: 0, range: NSRange(location: start, length: length))]
            verseLengths[n] = length
            text.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph]))
            // Room under the paragraph: its spacing after, set below (ChapterLayout.openRoom).
            if let points = room[n], points > 0 {
                roomBreaks[n] = text.length - 1
                if n == page.paragraphs.count {
                    // A line after the page's last paragraph, so the spacing below it is laid out.
                    text.append(NSAttributedString(string: "\u{200B}", attributes: [.font: font, .paragraphStyle: paragraph]))
                }
            }
        }
        Self.openRoom(room, at: roomBreaks, in: text)
        for (mark, anchor) in marks {
            for range in ranges(anchor) {
                Self.apply(mark, to: text, range: range, serif: serif, dark: dark)
            }
        }
        for anchor in notes {
            for range in ranges(anchor) {
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue, range: range)
                text.addAttribute(.underlineColor, value: palette.platform(palette.noteLine), range: range)
            }
        }
    }

    /// A paragraph's words in the text (for going to it).
    func range(paragraph n: Int) -> NSRange? {
        verseSegments[n]?.first?.range
    }
}
