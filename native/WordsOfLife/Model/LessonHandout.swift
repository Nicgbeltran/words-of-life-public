import Foundation
import CoreText
import CoreGraphics

// A group lesson's Handout (for the group: no leader's notes, no Tell/Find marks, the main point only
// when asked) and Leader's copy (everything), as a US Letter PDF (lane w1-lesson). Built with CoreText
// from a Sendable snapshot on a detached worker, as PrayerUIExport is: no SwiftData crosses it.
// The handout tries to fit one page: it shrinks the writing room, then the type down to 10 pt, and
// only then runs to more pages, and says so. A group lesson's handout is not a sermon's handout (the
// church's PDF kept with a sermon as its outline).
enum LessonHandout {
    struct Question: Sendable, Equatable {
        var kind: LessonKind
        var text: String
        /// "v. 3", "3:16", or "" with no verse.
        var verse: String
        var tell: Bool
        var leader: String
        /// Two versions of its words after a sync (the newest is printed; the leader's copy says so).
        var twoVersions: Bool
    }

    struct Content: Sendable, Equatable {
        var title: String
        var passage: String
        var mainPoint: String
        var printMainPoint: Bool
        /// The passage's verses, when "Print the passage" is on: ("3", words).
        var verses: [LessonVerseLine]
        var copyright: String
        var questions: [Question]
    }

    struct LessonVerseLine: Sendable, Equatable {
        var label: String
        var text: String
    }

    /// One paragraph of the page, with its look.
    struct Line: Sendable, Equatable {
        enum Style: Sendable, Equatable { case title, subtitle, heading, body, question, statement, note, small, room }
        var style: Style
        var text: String
    }

    struct Fit: Sendable, Equatable {
        /// Blank lines under each "let them find" question.
        var room: Int
        var size: Double
    }

    struct Made: Sendable {
        var data: Data
        var pages: Int
        var fit: Fit
        /// "The handout runs to 2 pages" when it couldn't fit one.
        var message: String?
    }

    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    static let margin: CGFloat = 54
    static let fits: [Fit] = {
        var all: [Fit] = []
        for room in stride(from: 4, through: 1, by: -1) { all.append(Fit(room: room, size: 12)) }
        for size in stride(from: 11.5, through: 10, by: -0.5) { all.append(Fit(room: 1, size: size)) }
        return all
    }()

    /// The page's paragraphs. The handout never holds a leader's note, a Tell/Find mark, a "two
    /// versions" mark or (unless asked) the main point.
    static func lines(_ content: Content, leader: Bool, room: Int) -> [Line] {
        var out: [Line] = []
        let title = content.title.trimmingCharacters(in: .whitespacesAndNewlines)
        out.append(Line(style: .title, text: title.isEmpty ? content.passage : title))
        out.append(Line(style: .subtitle, text: (title.isEmpty ? "Group lesson" : content.passage) + (leader ? " · Leader’s copy" : "")))
        let point = content.mainPoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !point.isEmpty, leader || content.printMainPoint { out.append(Line(style: .body, text: "Main point: " + point)) }
        if !content.verses.isEmpty {
            out.append(Line(style: .small, text: content.verses.map { "\($0.label) \($0.text)" }.joined(separator: " ")))
            if !content.copyright.isEmpty { out.append(Line(style: .note, text: content.copyright)) }
        }
        for kind in LessonKind.allCases {
            let questions = content.questions.filter { $0.kind == kind && (leader || !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            guard !questions.isEmpty else { continue }
            out.append(Line(style: .heading, text: kind.title))
            var number = 0
            for q in questions {
                let words = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let verse = q.verse.isEmpty ? "" : "(\(q.verse)) "
                if leader {
                    number += 1
                    let mark = q.tell ? "Tell them" : "Let them find"
                    out.append(Line(style: .question, text: "\(number). \(verse)\(words.isEmpty ? "(no words yet)" : words) [\(mark)]" + (q.twoVersions ? " [two versions]" : "")))
                    let note = q.leader.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !note.isEmpty { out.append(Line(style: .note, text: "Leader’s note: " + note)) }
                } else if q.tell {
                    // Told, not asked: a plain line, no number and no room to write.
                    out.append(Line(style: .statement, text: verse + words))
                } else {
                    number += 1
                    out.append(Line(style: .question, text: "\(number). \(verse)\(words)"))
                    for _ in 0..<room { out.append(Line(style: .room, text: " ")) }
                }
            }
        }
        return out
    }

    /// The page's words as plain text (what the PDF's text layer says, line by line).
    static func text(_ content: Content, leader: Bool) -> String {
        lines(content, leader: leader, room: 0).map(\.text).joined(separator: "\n")
    }

    static func attributed(_ lines: [Line], size: Double) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func font(_ name: String, _ pt: Double) -> CTFont { CTFontCreateWithName(name as CFString, pt, nil) }
        let regular = "Charter-Roman", bold = "Charter-Bold", italic = "Charter-Italic"
        for (i, line) in lines.enumerated() {
            let (face, pt, before, after, indent): (String, Double, Double, Double, Double) = switch line.style {
            case .title: (bold, size + 6, 0, 2, 0)
            case .subtitle: (regular, size, 0, size * 0.6, 0)
            case .heading: (bold, size + 1, size * 0.7, size * 0.25, 0)
            case .body: (regular, size, 0, size * 0.4, 0)
            case .question: (regular, size, size * 0.3, size * 0.15, 0)
            case .statement: (italic, size, size * 0.3, size * 0.15, 0)
            case .note: (italic, size - 1.5, 0, size * 0.2, 18)
            case .small: (regular, size - 2, 0, size * 0.3, 0)
            case .room: (regular, size, 0, size * 0.55, 0)
            }
            var settings: [CTParagraphStyleSetting] = []
            var b = CGFloat(before), a = CGFloat(after), ind = CGFloat(indent)
            withUnsafeBytes(of: &b) { settings.append(CTParagraphStyleSetting(spec: .paragraphSpacingBefore, valueSize: MemoryLayout<CGFloat>.size, value: $0.baseAddress!)) }
            withUnsafeBytes(of: &a) { settings.append(CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: MemoryLayout<CGFloat>.size, value: $0.baseAddress!)) }
            withUnsafeBytes(of: &ind) {
                settings.append(CTParagraphStyleSetting(spec: .headIndent, valueSize: MemoryLayout<CGFloat>.size, value: $0.baseAddress!))
                settings.append(CTParagraphStyleSetting(spec: .firstLineHeadIndent, valueSize: MemoryLayout<CGFloat>.size, value: $0.baseAddress!))
            }
            let style = CTParagraphStyleCreate(settings, settings.count)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font(face, pt),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            ]
            out.append(NSAttributedString(string: line.text + (i == lines.count - 1 ? "" : "\n"), attributes: attributes))
        }
        return out
    }

    private static var frame: CGRect { page.insetBy(dx: margin, dy: margin) }

    /// How many pages the words take, without drawing.
    static func pageCount(_ text: NSAttributedString) -> Int {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: frame, transform: nil)
        var offset = 0, pages = 0
        while offset < text.length {
            let f = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            let length = CTFrameGetVisibleStringRange(f).length
            pages += 1
            guard length > 0 else { break }
            offset += length
        }
        return max(pages, 1)
    }

    static func draw(_ text: NSAttributedString) throws -> (Data, Int) {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else { throw CocoaError(.fileWriteUnknown) }
        var box = page
        guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: frame, transform: nil)
        var offset = 0, pages = 0
        repeat {
            context.beginPDFPage(nil)
            let f = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            CTFrameDraw(f, context)
            let length = CTFrameGetVisibleStringRange(f).length
            context.endPDFPage()
            pages += 1
            guard length > 0 || text.length == 0 else { throw CocoaError(.fileWriteUnknown) }
            offset += length
        } while offset < text.length
        context.closePDF()
        return (output as Data, pages)
    }

    /// The handout (fitted to one page when it can) or the leader's copy (as long as it needs, 12 pt).
    static func pdf(_ content: Content, leader: Bool) throws -> Made {
        if leader {
            let fit = Fit(room: 0, size: 12)
            let (data, pages) = try draw(attributed(lines(content, leader: true, room: 0), size: fit.size))
            return Made(data: data, pages: pages, fit: fit, message: nil)
        }
        var chosen = fits[fits.count - 1]
        var text = attributed(lines(content, leader: false, room: chosen.room), size: chosen.size)
        for fit in fits {
            let candidate = attributed(lines(content, leader: false, room: fit.room), size: fit.size)
            if pageCount(candidate) == 1 { chosen = fit; text = candidate; break }
        }
        let (data, pages) = try draw(text)
        return Made(data: data, pages: pages, fit: chosen, message: pages > 1 ? "The handout runs to \(pages) pages" : nil)
    }
}

extension StudyActions {
    /// A lesson as the handout reads it: the newest words, live questions only, in order.
    func lessonHandoutContent(_ lesson: Lesson, library: Library?) -> LessonHandout.Content {
        let passage = lesson.passage
        let questions = lessonQuestionStates(lesson.uid).map { s in
            LessonHandout.Question(kind: s.kind, text: s.text,
                                   verse: s.record.verse.map { passage.verseLabel(chapter: s.record.verseChapter ?? passage.chapter, verse: $0) } ?? "",
                                   tell: s.record.tell, leader: s.leader, twoVersions: s.textHeads.count > 1 || s.leaderHeads.count > 1)
        }
        var verses: [LessonHandout.LessonVerseLine] = []
        if lesson.printPassage, let library {
            verses = passage.verses(in: library).map { v in
                LessonHandout.LessonVerseLine(label: passage.spansChapters ? "\(v.chapter):\(v.verse)" : "\(v.verse)", text: v.text)
            }
        }
        return LessonHandout.Content(title: lessonText(lesson.uid, .title), passage: passage.label, mainPoint: lessonText(lesson.uid, .point),
                                     printMainPoint: lesson.printMainPoint, verses: verses,
                                     copyright: verses.isEmpty ? "" : StudyDocument.copyright, questions: questions)
    }
}
