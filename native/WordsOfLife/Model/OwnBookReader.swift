import CryptoKit
import Foundation
import PDFKit
#if canImport(UIKit)
import UIKit
private typealias ReaderFont = UIFont
#else
import AppKit
private typealias ReaderFont = NSFont
#endif

/// Reads a book a person adds (Add a Book…, lane own-books) into what the books file holds for a
/// classic book: sections in reading order, each with its paragraphs in the sermons' block format
/// ("p", "h", "n"; words, italics and checked Scripture references). It runs once, on the device
/// the book is added on, off the main actor; the result is what syncs, so every device shows the
/// same pages and every note on the book finds its paragraph.
///
/// A PDF's chapters come from its own outline, else from its headings (larger type, "Chapter 3",
/// "THREE", "3. Title"), else in runs of pages. Running heads, page numbers and watermark lines are
/// dropped, hyphens rejoined, lines joined into paragraphs across pages (server/htmlbooks.py's
/// rule: a paragraph ends on a line that finishes a sentence and is shorter than most), and type
/// smaller than the body's kept as the edition's notes.
enum OwnBookReader {
    /// Kept with each book, so a later, better reader reads only the books added after it.
    static let version = 1
    /// The largest file Add a Book… takes (it syncs as the person's own data).
    static let maxBytes = 100 * 1024 * 1024
    /// A run of pages, when a book shows no chapters.
    static let pagesPerRun = 10

    enum Kind: String, Sendable, Codable {
        case pdf, epub, text
    }

    enum Span: Sendable, Equatable {
        case text(String)
        case italic(String)
        case ref(String, OpenLibrary.Ref)
    }

    struct Block: Sendable, Equatable {
        /// "p" a paragraph, "h" a heading inside the section, "n" the edition's note.
        var kind: String
        var spans: [Span]
        var plain: String {
            spans.map { span in
                switch span {
                case .text(let t), .italic(let t), .ref(let t, _): t
                }
            }.joined()
        }
    }

    struct Section: Sendable, Equatable {
        var title: String
        /// 0 for a top-level section; a section is inside the nearest one before it with less.
        var depth: Int
        var blocks: [Block]
        var words: Int { blocks.reduce(0) { $0 + OwnBookReader.words($1.plain) } }
    }

    /// How the book was split into sections.
    enum Split: String, Sendable, Codable {
        /// The PDF's own outline (its bookmarks).
        case outline
        /// Headings in the text.
        case headings
        /// Runs of pages (`pagesPerRun`), when nothing else was found or the person asked for it.
        case pages
        /// One section: a short text.
        case whole
    }

    enum Warning: Sendable, Equatable {
        /// Pages with no text to read: a scan.
        case noText
        /// A long book with one chapter found: offer runs of pages.
        case oneChapter
    }

    struct Book: Sendable {
        var title: String
        var author: String
        var kind: Kind
        var sections: [Section]
        var split: Split
        var pages: Int
        var warnings: [Warning]
        var references: Int {
            sections.reduce(0) { total, section in
                total + section.blocks.reduce(0) { n, block in
                    n + block.spans.filter { if case .ref = $0 { true } else { false } }.count
                }
            }
        }
        var words: Int { sections.reduce(0) { $0 + $1.words } }
    }

    /// What reading needs from the app, taken on the main actor and handed to the worker.
    struct Context: Sendable {
        /// The study Bible's books, as `References.scan` takes them.
        var books: [BookName]
        var check: VerseCheck

        struct BookName: Sendable, Equatable {
            var name: String
            var chapters: Int
        }

        var scanBooks: [(name: String, chapters: Int)] { books.map { ($0.name, $0.chapters) } }
    }

    enum Failure: Error, Equatable, LocalizedError {
        case tooLarge
        case unreadable
        case protected
        case empty

        var errorDescription: String? {
            switch self {
            case .tooLarge: "This file is larger than 100 MB."
            case .unreadable: "This file can’t be read as a PDF, an EPUB or text."
            case .protected: "This book is protected (DRM), so it can’t be read."
            case .empty: "There’s no text in this file to read."
            }
        }
    }

    // MARK: Reading a file

    /// What kind of book the bytes are, by their first bytes (a name can lie).
    static func kind(of data: Data, fileName: String) -> Kind? {
        if data.starts(with: Array("%PDF".utf8)) { return .pdf }
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .epub }
        let lower = fileName.lowercased()
        if lower.hasSuffix(".txt") || lower.hasSuffix(".md") || lower.hasSuffix(".text") {
            return String(data: data.prefix(4096), encoding: .utf8) == nil && String(data: data, encoding: .utf8) == nil ? nil : .text
        }
        // A file with no telling name that is plain UTF-8 text.
        if let head = String(data: data.prefix(4096), encoding: .utf8), !head.contains("\u{0}") { return .text }
        return nil
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a file into a book. `split`: the person's choice of runs of pages, else nil for the
    /// best found. `progress` is told a fraction as pages are read.
    static func read(_ data: Data, fileName: String, context: Context, split: Split? = nil,
                     progress: (Double) -> Void = { _ in }) throws -> Book {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        guard let kind = kind(of: data, fileName: fileName) else { throw Failure.unreadable }
        let fallbackTitle = title(fromFileName: fileName)
        switch kind {
        case .pdf:
            guard let doc = PDFDocument(data: data) else { throw Failure.unreadable }
            if doc.isLocked && !doc.unlock(withPassword: "") { throw Failure.protected }
            return readPDF(doc, fallbackTitle: fallbackTitle, context: context, split: split, progress: progress)
        case .epub:
            return try OwnBookEPUB.read(data, fallbackTitle: fallbackTitle, context: context, progress: progress)
        case .text:
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw Failure.unreadable }
            let book = readText(text, title: fallbackTitle, context: context)
            if book.sections.allSatisfy({ $0.blocks.isEmpty }) { throw Failure.empty }
            return book
        }
    }

    /// "the-pilgrims_progress.pdf" → "The pilgrims progress".
    static func title(fromFileName name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        let words = base.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map(String.init).joined(separator: " ")
        guard let first = words.first else { return "Untitled book" }
        return first.uppercased() + words.dropFirst()
    }

    // MARK: PDF

    /// A line of a page: its runs of words (italic or not) and its type size.
    struct Line: Sendable, Equatable {
        var runs: [(text: String, italic: Bool)]
        var size: Double
        var page: Int
        var text: String { runs.map(\.text).joined() }

        static func == (a: Line, b: Line) -> Bool {
            a.text == b.text && a.size == b.size && a.page == b.page
        }
    }

    static func readPDF(_ doc: PDFDocument, fallbackTitle: String, context: Context, split wanted: Split?,
                        progress: (Double) -> Void) -> Book {
        let count = doc.pageCount
        var pages: [[Line]] = []
        pages.reserveCapacity(count)
        for i in 0..<count {
            autoreleasepool {
                pages.append(doc.page(at: i).map { lines(of: $0, number: i) } ?? [])
            }
            progress(Double(i + 1) / Double(max(count, 1)) * 0.8)
        }
        let attributes = doc.documentAttributes ?? [:]
        let fileTitle = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fileAuthor = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let outline = outlineEntries(doc)
        var book = assemble(pages: pages, outline: outline, context: context, split: wanted)
        book.title = usableTitle(fileTitle) ? fileTitle : fallbackTitle
        book.author = fileAuthor
        progress(1)
        return book
    }

    /// A PDF's title attribute is often a file name or a printer's job ("Microsoft Word - ch1.doc").
    static func usableTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        guard title.count >= 3, title.count <= 200 else { return false }
        return !["microsoft word", ".doc", ".indd", ".qxd", ".pdf", "untitled"].contains { lower.contains($0) }
    }

    /// The page's lines, each with its runs and its largest type.
    static func lines(of page: PDFPage, number: Int) -> [Line] {
        guard let attributed = page.attributedString, attributed.length > 0 else { return [] }
        let string = attributed.string as NSString
        var out: [Line] = []
        var lineStart = 0
        let length = string.length
        while lineStart < length {
            var end = 0, contentsEnd = 0
            string.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
            let range = NSRange(location: lineStart, length: contentsEnd - lineStart)
            lineStart = max(end, lineStart + 1)
            guard range.length > 0 else { continue }
            var runs: [(String, Bool)] = []
            var size = 0.0
            attributed.enumerateAttribute(.font, in: range) { value, runRange, _ in
                let text = string.substring(with: runRange)
                var italic = false
                if let font = value as? ReaderFont {
                    size = max(size, Double(font.pointSize))
                    let name = font.fontName.lowercased()
                    italic = name.contains("italic") || name.contains("oblique")
                }
                if let last = runs.last, last.1 == italic {
                    runs[runs.count - 1].0 += text
                } else {
                    runs.append((text, italic))
                }
            }
            let line = Line(runs: runs, size: size, page: number)
            if !line.text.trimmingCharacters(in: .whitespaces).isEmpty { out.append(line) }
        }
        return out
    }

    struct OutlineEntry: Sendable, Equatable {
        var title: String
        var depth: Int
        var page: Int
    }

    /// The PDF's outline (bookmarks), in order, each with the page it opens.
    static func outlineEntries(_ doc: PDFDocument) -> [OutlineEntry] {
        guard let root = doc.outlineRoot else { return [] }
        var out: [OutlineEntry] = []
        func walk(_ item: PDFOutline, depth: Int) {
            for i in 0..<item.numberOfChildren {
                guard let child = item.child(at: i) else { continue }
                let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let page = destination?.page, !title.isEmpty {
                    let index = doc.index(for: page)
                    if index != NSNotFound { out.append(OutlineEntry(title: title, depth: depth, page: index)) }
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return out
    }

    // MARK: Building the book from pages of lines (PDFKit-free, so the tests can give it lines)

    static func assemble(pages rawPages: [[Line]], outline: [OutlineEntry], context: Context, split wanted: Split?) -> Book {
        let pages = withoutFurniture(rawPages)
        let all = pages.flatMap { $0 }
        let body = bodySize(all)
        let width = typicalLength(all, body: body)
        let textChars = all.reduce(0) { $0 + $1.text.count }
        var warnings: [Warning] = []
        if rawPages.count > 0 && Double(textChars) / Double(rawPages.count) < 40 { warnings.append(.noText) }

        var drafts: [(title: String, depth: Int, lines: [Line])] = []
        var split: Split
        if wanted == .pages {
            split = .pages
            drafts = runsOfPages(pages)
        } else if let byOutline = byOutline(pages, outline: outline) {
            split = .outline
            drafts = byOutline
        } else if let byHeadings = byHeadings(pages, body: body, width: width) {
            split = .headings
            drafts = byHeadings
        } else if pages.count > pagesPerRun * 2 {
            split = .pages
            drafts = runsOfPages(pages)
        } else {
            split = .whole
            drafts = [("Text", 0, all)]
        }
        if split == .pages || split == .whole, pages.count > pagesPerRun * 2, wanted != .pages { warnings.append(.oneChapter) }
        if split == .headings || split == .outline, drafts.count == 1, pages.count > pagesPerRun * 2 { warnings.append(.oneChapter) }

        var sections: [Section] = []
        for draft in drafts {
            let context0 = sectionPassage(draft.title, context: context)
            let blocks = paragraphs(draft.lines, body: body, width: width, title: draft.title).map {
                linked($0, context: context, around: context0)
            }
            sections.append(Section(title: draft.title, depth: draft.depth, blocks: blocks))
        }
        return Book(title: "", author: "", kind: .pdf, sections: sections, split: split, pages: rawPages.count, warnings: warnings)
    }

    /// The pages without running heads, page numbers and watermark lines: a first or last line
    /// that repeats (its digits aside) on many pages, a line that is only a number, a printer's slug.
    static func withoutFurniture(_ pages: [[Line]]) -> [[Line]] {
        func key(_ text: String) -> String {
            text.lowercased().filter { !$0.isNumber && !$0.isWhitespace && $0 != "." && $0 != "-" && $0 != "–" }
        }
        var counts: [String: Int] = [:]
        for page in pages {
            let edges = Array(page.prefix(2)) + Array(page.suffix(2))
            for k in Set(edges.map { key($0.text) }) where !k.isEmpty { counts[k, default: 0] += 1 }
        }
        let often = max(3, pages.count / 4)
        return pages.map { page in
            page.enumerated().filter { i, line in
                let text = line.text.trimmingCharacters(in: .whitespaces)
                if isWatermark(text) { return false }
                let atEdge = i < 2 || i >= page.count - 2
                guard atEdge else { return true }
                // "Chapter 1", "Chapter 2"… look alike without their numbers, but are no running head.
                if isChapterMark(text) { return true }
                if isFolio(text) { return false }
                let k = key(text)
                return k.isEmpty ? !text.allSatisfy(\.isNumber) : (counts[k] ?? 0) < often
            }.map(\.element)
        }
    }

    /// A page number: "12", "xiv", "- 12 -", "Page 12".
    static func isFolio(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " -–—|·."))
        if t.isEmpty { return true }
        if t.allSatisfy(\.isNumber), t.count <= 4 { return true }
        if t.count <= 7, t.allSatisfy({ "ivxlc".contains($0) }) { return true }
        if t.hasPrefix("page "), t.dropFirst(5).allSatisfy(\.isNumber) { return true }
        return false
    }

    /// A download site's stamp or a printer's slug (server/htmlbooks.py `unstamped`).
    static func isWatermark(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("pdfdrive") || lower.contains("www.ebook") { return true }
        return [".indd", ".qxd", ".qxp"].contains { lower.contains($0) }
    }

    /// The body's type size: the size most characters are set in.
    static func bodySize(_ lines: [Line]) -> Double {
        var weight: [Double: Int] = [:]
        for line in lines where line.size > 0 { weight[(line.size * 2).rounded() / 2, default: 0] += line.text.count }
        return weight.max { $0.value < $1.value }?.key ?? 0
    }

    /// The length of a full line of body text: the 90th percentile of the body's line lengths.
    static func typicalLength(_ lines: [Line], body: Double) -> Int {
        let lengths = lines.filter { body == 0 || abs($0.size - body) < 1 }.map { $0.text.count }.sorted()
        guard !lengths.isEmpty else { return 60 }
        return max(20, lengths[min(lengths.count - 1, Int(Double(lengths.count) * 0.9))])
    }

    static let numberWords = ["ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE", "TEN", "ELEVEN",
                              "TWELVE", "THIRTEEN", "FOURTEEN", "FIFTEEN", "SIXTEEN", "SEVENTEEN", "EIGHTEEN", "NINETEEN",
                              "TWENTY"]

    /// "Chapter 3", "CHAPTER III", "THREE", "Part 2", "Book One".
    static func isChapterMark(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count <= 60 else { return false }
        let upper = t.uppercased()
        if numberWords.contains(upper) { return true }
        let words = upper.split(separator: " ")
        guard let first = words.first, ["CHAPTER", "PART", "BOOK", "LECTURE", "SERMON", "LESSON"].contains(String(first)),
              words.count >= 2 else { return false }
        let second = String(words[1]).trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
        return second.allSatisfy(\.isNumber) || second.allSatisfy({ "IVXLC".contains($0) }) || numberWords.contains(second)
    }

    /// A heading by its look: larger than the body, short, not a sentence.
    static func isHeading(_ line: Line, body: Double) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 90 else { return false }
        if isChapterMark(t) { return true }
        guard body > 0, line.size >= body * 1.25 else { return false }
        return t.rangeOfCharacter(from: .letters) != nil
    }

    /// Sections from the outline, when it names at least two different pages.
    static func byOutline(_ pages: [[Line]], outline: [OutlineEntry]) -> [(title: String, depth: Int, lines: [Line])]? {
        let entries = outline.filter { $0.page < pages.count }
        guard Set(entries.map(\.page)).count >= 2 else { return nil }
        // Where each entry starts: the line on its page that begins with its title, else the page's top.
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        var starts: [(entry: OutlineEntry, page: Int, line: Int)] = []
        for entry in entries {
            let key = String(norm(entry.title).prefix(24))
            let at = pages[entry.page].firstIndex { !key.isEmpty && norm($0.text).hasPrefix(String(key.prefix(max(4, min(key.count, norm($0.text).count))))) } ?? 0
            starts.append((entry, entry.page, at))
        }
        starts.sort { ($0.page, $0.line) < ($1.page, $1.line) }
        var out: [(String, Int, [Line])] = []
        let flat = pages.enumerated().flatMap { p, lines in lines.enumerated().map { (p, $0.offset, $0.element) } }
        func index(_ page: Int, _ line: Int) -> Int { flat.firstIndex { $0.0 == page && $0.1 >= line } ?? flat.count }
        let first = index(starts[0].page, starts[0].line)
        if first > 0 {
            let before = flat[0..<first].map(\.2)
            if words(before.map(\.text).joined(separator: " ")) >= 40 { out.append(("Front matter", 0, before)) }
        }
        for (k, start) in starts.enumerated() {
            let from = index(start.page, start.line)
            let to = k + 1 < starts.count ? index(starts[k + 1].page, starts[k + 1].line) : flat.count
            var lines = from < to ? flat[from..<to].map(\.2) : []
            // The title line itself is the section's title, not a heading in it.
            if let top = lines.first, norm(top.text) == norm(start.entry.title) { lines.removeFirst() }
            out.append((start.entry.title, start.entry.depth, lines))
        }
        return out
    }

    /// Sections from headings, when at least three are found and they aren't most of the lines.
    static func byHeadings(_ pages: [[Line]], body: Double, width: Int) -> [(title: String, depth: Int, lines: [Line])]? {
        let all = pages.flatMap { $0 }
        var marks: [Int] = []
        for (i, line) in all.enumerated() where isHeading(line, body: body) {
            // A chapter mark counts; a merely large line counts when it isn't inside a run of them.
            marks.append(i)
        }
        // Lines of a title set over two lines ("CHAPTER 3" / "The Law") make one heading.
        var groups: [[Int]] = []
        for i in marks {
            if let last = groups.last?.last, last == i - 1 { groups[groups.count - 1].append(i) } else { groups.append([i]) }
        }
        let chapterish = groups.filter { $0.contains { isChapterMark(all[$0].text) } }
        let chosen = chapterish.count >= 3 ? chapterish : groups
        guard chosen.count >= 3, chosen.count <= max(3, all.count / 8) else { return nil }
        var out: [(String, Int, [Line])] = []
        if let first = chosen.first?.first, first > 0 {
            let before = Array(all[0..<first])
            if words(before.map(\.text).joined(separator: " ")) >= 40 { out.append(("Front matter", 0, before)) }
        }
        for (k, group) in chosen.enumerated() {
            let title = group.map { all[$0].text.trimmingCharacters(in: .whitespaces) }.joined(separator: isChapterMark(all[group[0]].text) && group.count > 1 ? ": " : " ")
            let from = group.last! + 1
            let to = k + 1 < chosen.count ? chosen[k + 1].first! : all.count
            out.append((title, 0, from < to ? Array(all[from..<to]) : []))
        }
        return out
    }

    static func runsOfPages(_ pages: [[Line]]) -> [(title: String, depth: Int, lines: [Line])] {
        stride(from: 0, to: pages.count, by: pagesPerRun).map { start in
            let end = min(pages.count, start + pagesPerRun)
            return ("Pages \(start + 1)–\(end)", 0, pages[start..<end].flatMap { $0 })
        }
    }

    // MARK: Paragraphs

    /// A paragraph's text with where its italics are (UTF-16), before references are found.
    struct Draft: Sendable, Equatable {
        var kind: String
        var text: String
        var italics: [NSRange]
    }

    static let sentenceEnd = CharacterSet(charactersIn: ".!?:;\"”’)]")

    /// Lines into paragraphs: a paragraph ends on a line that finishes a sentence and is shorter
    /// than 85% of a full line; a heading in the section is its own block; smaller type is a note.
    static func paragraphs(_ lines: [Line], body: Double, width: Int, title: String) -> [Draft] {
        var out: [Draft] = []
        var current: Draft?
        func flush() {
            if let c = current, !c.text.trimmingCharacters(in: .whitespaces).isEmpty { out.append(c) }
            current = nil
        }
        func append(_ line: Line, kind: String) {
            if current == nil || current?.kind != kind { flush(); current = Draft(kind: kind, text: "", italics: []) }
            var text = current!.text
            let first = line.text.trimmingCharacters(in: .whitespaces)
            if text.hasSuffix("-"), let c = first.first, c.isLowercase {
                text.removeLast()   // "conse-" + "quence"
            } else if !text.isEmpty {
                text += " "
            }
            for run in line.runs {
                let piece = text.isEmpty || text.hasSuffix(" ") ? String(run.text.drop { $0 == " " }) : run.text
                let start = (text as NSString).length
                text += piece
                if run.italic, !piece.trimmingCharacters(in: .whitespaces).isEmpty {
                    current!.italics.append(NSRange(location: start, length: (piece as NSString).length))
                }
            }
            current!.text = text.replacingOccurrences(of: "  ", with: " ")
        }
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            if isHeading(line, body: body) {
                flush()
                out.append(Draft(kind: "h", text: text, italics: []))
                continue
            }
            let isNote = body > 0 && line.size > 0 && line.size < body * 0.85
            append(line, kind: isNote ? "n" : "p")
            let ends = text.unicodeScalars.last.map { sentenceEnd.contains($0) } ?? false
            if ends && text.count < Int(Double(width) * 0.85) { flush() }
        }
        flush()
        return out
    }

    /// A plain text file: paragraphs at blank lines; sections at "# " lines or chapter marks.
    static func readText(_ text: String, title: String, context: Context) -> Book {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let chunks = normalized.components(separatedBy: "\n\n").map {
            $0.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        }.filter { !$0.isEmpty }
        var drafts: [(title: String, blocks: [Draft])] = []
        func isMark(_ s: String) -> Bool { s.hasPrefix("# ") || s.hasPrefix("## ") || isChapterMark(s) }
        let marks = chunks.filter(isMark).count
        for chunk in chunks {
            if marks >= 2, isMark(chunk) {
                drafts.append((chunk.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), []))
            } else {
                if drafts.isEmpty { drafts.append((marks >= 2 ? "Front matter" : "Text", [])) }
                drafts[drafts.count - 1].blocks.append(Draft(kind: "p", text: chunk, italics: []))
            }
        }
        let sections = drafts.map { draft -> Section in
            let around = sectionPassage(draft.title, context: context)
            return Section(title: draft.title, depth: 0, blocks: draft.blocks.map { linked($0, context: context, around: around) })
        }
        return Book(title: title, author: "", kind: .text, sections: sections, split: marks >= 2 ? .headings : .whole,
                    pages: 0, warnings: [])
    }

    // MARK: References

    /// The passage a section's title names ("Romans 8:1–11"), for "v. 5" in its paragraphs.
    static func sectionPassage(_ title: String, context: Context) -> PassageRef? {
        References.scan(title, books: context.scanBooks, options: .lists).first?.passage
    }

    /// A paragraph with its references as links, each checked against the chapter's verses; one
    /// that names a verse the chapter hasn't stays words.
    static func linked(_ draft: Draft, context: Context, around: PassageRef?) -> Block {
        let text = draft.text as NSString
        var refs: [(NSRange, OpenLibrary.Ref)] = []
        for found in References.scan(draft.text, books: context.scanBooks, context: around, options: .prose) {
            guard let span = context.check.span(found.passage) else { continue }
            refs.append((found.range, OpenLibrary.Ref(book: found.passage.book, start: span.start, finish: span.finish)))
        }
        var spans: [Span] = []
        func plain(_ range: NSRange) {
            // Words between references, split where italics start and end.
            var at = range.location
            let end = NSMaxRange(range)
            for italic in draft.italics.sorted(by: { $0.location < $1.location }) {
                let i = NSIntersectionRange(italic, range)
                guard i.length > 0, i.location >= at else { continue }
                if i.location > at { spans.append(.text(text.substring(with: NSRange(location: at, length: i.location - at)))) }
                spans.append(.italic(text.substring(with: i)))
                at = NSMaxRange(i)
            }
            if at < end { spans.append(.text(text.substring(with: NSRange(location: at, length: end - at)))) }
        }
        var at = 0
        for (range, ref) in refs where range.location >= at {
            if range.location > at { plain(NSRange(location: at, length: range.location - at)) }
            spans.append(.ref(text.substring(with: range), ref))
            at = NSMaxRange(range)
        }
        if at < text.length { plain(NSRange(location: at, length: text.length - at)) }
        return Block(kind: draft.kind, spans: spans)
    }

    static func words(_ text: String) -> Int {
        text.split { $0.isWhitespace }.count
    }

    // MARK: The books file's format

    /// A section's paragraphs as the books file stores them: zlib-compressed JSON (Python's
    /// `zlib.compress`), which `Sermons.blocks` reads.
    static func body(_ blocks: [Block]) -> Data {
        let rows: [[String: Any]] = blocks.map { block in
            ["t": block.kind, "s": block.spans.map { span -> Any in
                switch span {
                case .text(let t): return t
                case .italic(let t): return ["i": t]
                case .ref(let label, let ref): return ["r": label, "b": ref.book, "s": ref.start, "f": ref.finish]
                }
            }]
        }
        let json = (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])) ?? Data("[]".utf8)
        return zlib(json)
    }

    /// zlib's format: a two-byte header, raw deflate, the Adler-32 of the data.
    static func zlib(_ data: Data) -> Data {
        let deflated = (try? (data as NSData).compressed(using: .zlib) as Data) ?? Data()
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        let check = (b << 16) | a
        var out = Data([0x78, 0x9C])
        out.append(deflated)
        out.append(contentsOf: [UInt8(check >> 24), UInt8((check >> 16) & 0xFF), UInt8((check >> 8) & 0xFF), UInt8(check & 0xFF)])
        return out
    }

    /// The blocks back from the books file's format (the sermons' reader, as the reader uses it).
    static func blocks(_ body: Data) -> [Block] {
        Sermons.blocks(body).map { block in
            Block(kind: block.kind, spans: block.spans.map { span in
                switch span {
                case .text(let t): .text(t)
                case .italic(let t): .italic(t)
                case .ref(let label, let ref): ref.map { .ref(label, $0) } ?? .text(label)
                case .web(let label, _): .text(label)  // a book he adds never has one
                }
            })
        }
    }
}
