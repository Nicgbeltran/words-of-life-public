import Foundation
import SwiftData

/// Readable study documents (server/documents.py; the web app's Study document): chosen notes and
/// highlights in Bible order, each note under its exact words with its highlight, standalone
/// highlights, and tags; as Markdown (to save) and as HTML on white paper (to print or save as
/// PDF). Trash never goes in.
struct StudyDocument {
    struct Verse {
        var number: Int
        var text: String
        var from: Int
        var to: Int
    }
    struct Entry {
        var type: String
        var reference: String
        var quote: String
        var body: String?
        var color: String?
        var highlightLabel: String?
        var notebook: String?
        var tags: [String]
        var verses: [Verse] = []
        /// A note's title (idea 6), after its reference in the heading.
        var title = ""
    }
    struct Section {
        var title: String
        var entries: [Entry]
    }

    var title: String
    var introduction: String
    var notes: Int
    var highlights: Int
    var sections: [Section]
    var showNotebook: Bool
    var generated = Date.now
    // w1-studies: a study's Study document counts its answers ("3 answers"), not notes and highlights.
    var countsAnswers = false
    var counts: String {
        if countsAnswers { return "\(notes) \(notes == 1 ? "answer" : "answers")" }
        return "\(notes) \(notes == 1 ? "note" : "notes") · \(highlights) \(highlights == 1 ? "highlight" : "highlights")"
    }
    // end w1-studies

    static let colorNames = ["gold": "Yellow", "green": "Green", "blue": "Blue", "rose": "Pink", "purple": "Purple",
                             "orange": "Orange", "red": "Red", "gray": "Gray", "brown": "Brown"]
    static let copyright = "\(StudyBible.copyright) Personal study, exported from Words of Life."

    // MARK: Building

    /// The document for these notes and highlights (`fullVerses`: the whole verses, the chosen
    /// words marked; `includeMarks`: standalone highlights too).
    @MainActor
    static func build(notes chosenNotes: [Note], marks: [Mark], title: String, introduction: String, fullVerses: Bool, includeMarks: Bool,
                      actions: StudyActions, library: Library, bookOrder: [String: Int]) -> StudyDocument {
        let notes = chosenNotes.filter { $0.deletedAt == nil }
        let notebooks = Dictionary(actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        var shownWithNote = Set<String>()
        func describe(_ m: Mark) -> String {
            (m.presetName.isEmpty ? "" : m.presetName + ": ") + "\(colorNames[m.color] ?? m.color) \((HighlightStyle.named(m.style)?.label ?? m.style).lowercased())"
        }
        // The Bible's verses only: a commentary's John 3 page has book "John" and chapter 3 too.
        func verses(_ a: Anchor) -> [Verse] {
            guard fullVerses, a.resource == StudyBible.id else { return [] }
            return (a.chapter...max(a.chapter, a.endChapter ?? a.chapter)).flatMap { number -> [Verse] in
                guard let chapter = library.chapter(a.book, number), let part = a.projected(in: chapter), part.start <= part.end else { return [] }
                return chapter.verses.filter { (part.start...part.end).contains($0.number) && !$0.missing }.map { v in
                    Verse(number: v.number, text: v.text, from: v.number == part.start ? part.startOffset : 0,
                          to: v.number == part.end ? part.endOffset : v.text.utf16Length)
                }
            }
        }
        // Where an item is, and the section it goes under: "Romans 8"; a sermon's own page (on no
        // words) by its sermon's title, under Sermons; a book's page under its book.
        func place(_ a: Anchor) -> (reference: String, section: String) {
            if a.resource == StudyBible.id { return (a.reference, "\(a.book) \(a.chapter)") }
            if let uid = SermonRecord.sermonUID(of: a.resource) { return (actions.sermon(uid)?.displayTitle ?? "Sermon notes", "Sermons") }
            let reference = a.reference
            return (reference, reference.components(separatedBy: " · ").first ?? reference)
        }
        var rows: [(key: (Int, Int, Int, Int, Int, Date), entry: Entry, section: String)] = []
        for n in notes {
            let mark = n.highlightUID.flatMap { id in marks.first { $0.uid == id } } ?? marks.first { $0.anchor.sameWords(n.anchor) }
            if let mark { shownWithNote.insert(mark.uid) }
            let tags = Set(actions.tags(of: n.uid).map(\.name) + (mark.map { actions.tags(of: $0.uid).map(\.name) } ?? []))
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            let when = actions.current(n)?.createdAt ?? n.createdAt
            let at = place(n.anchor)
            rows.append(((n.anchor.isScripture ? bookOrder[n.book] ?? 999 : 999, n.chapter, n.start, n.startOffset, 0, when),
                         Entry(type: "note", reference: at.reference, quote: n.anchor.fullQuote, body: actions.body(n), color: mark?.color,
                               highlightLabel: mark.map(describe), notebook: n.notebookUID.flatMap { notebooks[$0] }, tags: tags,
                               verses: verses(n.anchor), title: n.title), at.section))
        }
        if includeMarks {
            for m in marks where !shownWithNote.contains(m.uid) {
                let tags = actions.tags(of: m.uid).map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                let at = place(m.anchor)
                rows.append(((m.anchor.isScripture ? bookOrder[m.book] ?? 999 : 999, m.chapter, m.start, m.startOffset, 1, m.updatedAt),
                             Entry(type: "highlight", reference: at.reference, quote: m.quote, body: nil, color: m.color,
                                   highlightLabel: describe(m), notebook: m.notebookUID.flatMap { notebooks[$0] }, tags: tags,
                                   verses: verses(m.anchor)), at.section))
            }
        }
        rows.sort { a, b in
            // Books' pages and sermons (all after the Bible) kept together by their section.
            if a.key.0 == b.key.0, a.key.0 == 999, a.section != b.section { return a.section < b.section }
            return a.key < b.key
        }
        var sections: [Section] = []
        for row in rows {
            let heading = row.section
            if sections.last?.title != heading { sections.append(Section(title: heading, entries: [])) }
            sections[sections.count - 1].entries.append(row.entry)
        }
        let entries = rows.map(\.entry)
        return StudyDocument(title: title.isEmpty ? "Notes & highlights" : String(title.prefix(120)), introduction: introduction.trimmingCharacters(in: .whitespacesAndNewlines),
                             notes: entries.filter { $0.type == "note" }.count, highlights: entries.filter { $0.color != nil }.count,
                             sections: sections, showNotebook: Set(entries.map { $0.notebook ?? "" }).count > 1)
    }

    var filename: String {
        let name = title.replacing(#/[\x00-\x1f\/\\:*?"<>|]+/#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return String((name.isEmpty ? "Study" : name).prefix(80)) + ".md"
    }

    // MARK: Markdown (documents.py `to_markdown`)

    /// Scripture and quotes are literal text: keep Markdown from reading them as markup.
    static func escape(_ text: String) -> String {
        var out = text.replacing(#/([\\`*_\[\]<>|=#~])/#) { "\\" + $0.1 }
        out = out.replacing(#/^(\s*)([-+])(\s)/#) { "\($0.1)\\\($0.2)\($0.3)" }
        return out.replacing(#/^(\s*\d+)\./#) { "\($0.1)\\." }
    }

    /// Bold markers must touch the words: "**no **" is not bold in Markdown.
    static func emphasize(_ text: String) -> String {
        let core = text.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty, let range = text.range(of: core) else { return text }
        return String(text[..<range.lowerBound]) + "**\(core)**" + String(text[range.upperBound...])
    }

    static func exported(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMMM yyyy"
        return f.string(from: date)
    }

    func markdown(drawing: (String) -> String) -> String {
        func pictures(_ text: String) -> String {
            text.replacing(#/!\[([^\]\n]*)\]\(drawing:([0-9a-f-]{36})\)/#) { "![\($0.1)](\(drawing(String($0.2))))" }
        }
        var lines = ["# \(title.split(whereSeparator: \.isWhitespace).joined(separator: " "))", "",
                     "\(StudyBible.id) · \(counts) · Exported \(Self.exported(generated))", ""]
        if !introduction.isEmpty { lines += [pictures(introduction), ""] }
        if sections.isEmpty { lines += ["_Nothing to show yet._", ""] }
        for section in sections {
            lines += ["## \(section.title)", ""]
            for e in section.entries {
                lines += ["### \(e.reference)" + (e.title.isEmpty ? "" : " · " + Self.escape(e.title)), ""]
                if !e.verses.isEmpty {
                    for v in e.verses {
                        let before = v.text.utf16Slice(0, v.from), words = v.text.utf16Slice(v.from, v.to), after = v.text.utf16Slice(v.to)
                        lines += ["> **\(v.number)** \(Self.escape(before))\(Self.emphasize(Self.escape(words)))\(Self.escape(after))", ">"]
                    }
                    lines.removeLast()
                    lines.append("")
                } else if !e.quote.isEmpty {  // a sermon's own page is on no words: its heading, then its words
                    lines += e.quote.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + Self.escape(String($0)) }
                    lines.append("")
                }
                var meta: [String] = []
                if let label = e.highlightLabel { meta.append(label) }
                if let notebook = e.notebook, showNotebook { meta.append("Notebook: " + notebook) }
                if !e.tags.isEmpty { meta.append("Tags: " + e.tags.joined(separator: ", ")) }
                if !meta.isEmpty { lines += ["_" + Self.escape(meta.joined(separator: " · ")) + "_", ""] }
                if let body = e.body, !body.isEmpty { lines += [pictures(body.trimmingCharacters(in: .whitespacesAndNewlines)), ""] }
            }
        }
        lines += ["---", "", Self.copyright, ""]
        return lines.joined(separator: "\n")
    }

    // MARK: Printing

    static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Note text as HTML: its bold, italic and highlight, line breaks, and drawings as pictures.
    static func noteHTML(_ body: String, drawing: (String) -> String) -> String {
        var out = html(body)
        out = out.replacing(#/!\[([^\]\n]*)\]\(drawing:([0-9a-f-]{36})\)/#) { "<br><img src=\"\(drawing(String($0.2)))\" width=\"420\"><br>" }
        out = out.replacing(#/\*\*([^*]+)\*\*/#) { "<b>\($0.1)</b>" }
        out = out.replacing(#/\*([^*]+)\*/#) { "<i>\($0.1)</i>" }
        out = out.replacing(#/==([^=]+)==/#) { "<span style=\"background-color:#f5e8aa\">\($0.1)</span>" }
        return out.replacingOccurrences(of: "\n", with: "<br>")
    }

    /// The document on white paper, with highlight colours, for printing or saving as PDF.
    func printable(drawing: (String) -> String) -> String {
        let fills = ChapterLayout.highlightColors.mapValues(\.light)
        var parts = ["<html><head><meta charset=\"utf-8\"><style>",
                     "body{font-family:\(ReadingStyle.printFontFamily);font-size:12pt;color:#1f2a25;background:#fff}",
                     "h1{font-size:20pt;margin:0} h2{font-size:14pt;margin-top:18pt;border-bottom:1px solid #ccd} h3{font-size:11pt;color:#2f7d4f;margin-bottom:2pt}",
                     ".meta{font-size:9pt;color:#555} .quote{font-style:italic} .small{font-size:9pt;color:#666}",
                     "</style></head><body>",
                     "<h1>\(Self.html(title))</h1>",
                     "<p class=\"small\">\(StudyBible.id) · \(counts) · \(Self.exported(generated))</p>"]
        if !introduction.isEmpty { parts.append("<p>\(Self.noteHTML(introduction, drawing: drawing))</p>") }
        for section in sections {
            parts.append("<h2>\(Self.html(section.title))</h2>")
            for e in section.entries {
                parts.append("<h3>\(Self.html(e.reference + (e.title.isEmpty ? "" : " · " + e.title)))</h3>")
                let fill = e.color.flatMap { fills[$0] } ?? "#f5e8aa"
                if !e.verses.isEmpty {
                    let verses = e.verses.map { v in
                        "<sup>\(v.number)</sup>\(Self.html(v.text.utf16Slice(0, v.from)))<span style=\"background-color:\(fill)\"><b>\(Self.html(v.text.utf16Slice(v.from, v.to)))</b></span>\(Self.html(v.text.utf16Slice(v.to)))"
                    }
                    parts.append("<p>\(verses.joined(separator: " "))</p>")
                } else if !e.quote.isEmpty {  // a sermon's own page is on no words
                    let quote = Self.html(e.quote).replacingOccurrences(of: "\n", with: " ")
                    parts.append(e.color == nil ? "<p class=\"quote\">\(Quotation.marked(quote))</p>"
                                 : "<p class=\"quote\"><span style=\"background-color:\(fill)\">\(Quotation.marked(quote))</span></p>")
                }
                var meta: [String] = []
                if let label = e.highlightLabel { meta.append(label) }
                if let notebook = e.notebook, showNotebook { meta.append("Notebook: " + notebook) }
                if !e.tags.isEmpty { meta.append("Tags: " + e.tags.joined(separator: ", ")) }
                if !meta.isEmpty { parts.append("<p class=\"meta\">\(Self.html(meta.joined(separator: " · ")))</p>") }
                if let body = e.body, !body.isEmpty { parts.append("<p>\(Self.noteHTML(body, drawing: drawing))</p>") }
            }
        }
        parts += ["<hr><p class=\"small\">\(Self.copyright)</p></body></html>"]
        return parts.joined(separator: "\n")
    }
}

extension DrawingFormat {
    /// A drawing as SVG on light paper (server/drawings.py `render_svg`), for Markdown.
    static func svg(_ d: DrawingData) -> String {
        func fmt(_ v: Double) -> String {
            var s = String(format: "%.1f", v)
            if s.hasSuffix(".0") { s.removeLast(2) }
            return s
        }
        func smooth(_ points: [[Double]]) -> String {
            var path = "M\(fmt(points[0][0])) \(fmt(points[0][1]))"
            if points.count > 2 {
                for i in 1..<(points.count - 1) {
                    let a = points[i], b = points[i + 1]
                    path += "Q\(fmt(a[0])) \(fmt(a[1])) \(fmt((a[0] + b[0]) / 2)) \(fmt((a[1] + b[1]) / 2))"
                }
            }
            return path + "L\(fmt(points[points.count - 1][0])) \(fmt(points[points.count - 1][1]))"
        }
        let paper = paperColors.light
        var parts = ["<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(d.width) \(d.height)\" width=\"\(d.width)\" height=\"\(d.height)\">",
                     "<rect width=\"\(d.width)\" height=\"\(d.height)\" fill=\"\(paper.fill)\"/>"]
        if DrawingFormat.ruling(d.paper) == "dotted" {
            // server/drawings.py paper_svg: a round end on each line with no length, one dot each.
            let across = Array(stride(from: lineGap, to: d.width, by: lineGap)).count
            let rows = across == 0 ? [] : stride(from: lineGap, to: d.height, by: lineGap).map {
                "M\(lineGap) \($0)h0" + String(repeating: "m\(lineGap) 0h0", count: across - 1)
            }
            if !rows.isEmpty {
                parts.append("<path d=\"\(rows.joined())\" stroke=\"\(paper.rule)\" stroke-width=\"\(Int(dotRadius * 2))\" stroke-linecap=\"round\" fill=\"none\"/>")
            }
        } else if DrawingFormat.ruling(d.paper) != "plain" {
            var lines = stride(from: lineGap, to: d.height, by: lineGap).map { "M0 \($0)H\(d.width)" }
            if DrawingFormat.ruling(d.paper) == "grid" { lines += stride(from: lineGap, to: d.width, by: lineGap).map { "M\($0) 0V\(d.height)" } }
            parts.append("<path d=\"\(lines.joined())\" stroke=\"\(paper.rule)\" stroke-width=\"1\" fill=\"none\"/>")
        }
        // Two decimals, for see-through amounts.
        func fmt2(_ v: Double) -> String {
            var s = String(format: "%.2f", v)
            while s.contains("."), s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
            return s
        }
        func poly(_ points: [SIMD2<Double>], close: Bool = false) -> String {
            guard let first = points.first else { return "" }
            return "M\(fmt(first.x)) \(fmt(first.y))" + points.dropFirst().map { "L\(fmt($0.x)) \(fmt($0.y))" }.joined() + (close ? "Z" : "")
        }
        // Tape patterns, as server/drawings.py's TAPE_PATTERN_SVG; shapes under everything.
        let patterns = Set(d.tapes.map(\.pattern)).subtracting([""]).sorted()
        if !patterns.isEmpty {
            let svg = ["stripes": "<pattern id=\"wol-tape-stripes\" width=\"7.07\" height=\"10\" patternUnits=\"userSpaceOnUse\" patternTransform=\"rotate(45)\"><rect width=\"2.5\" height=\"10\" fill=\"#fff\" fill-opacity=\"0.42\"/></pattern>",
                       "dots": "<pattern id=\"wol-tape-dots\" width=\"10\" height=\"10\" patternUnits=\"userSpaceOnUse\"><circle cx=\"5\" cy=\"5\" r=\"1.8\" fill=\"#fff\" fill-opacity=\"0.42\"/></pattern>",
                       "grid": "<pattern id=\"wol-tape-grid\" width=\"10\" height=\"10\" patternUnits=\"userSpaceOnUse\"><path d=\"M0 5H10M5 0V10\" stroke=\"#fff\" stroke-opacity=\"0.42\" stroke-width=\"1.5\"/></pattern>"]
            parts.append("<defs>" + patterns.compactMap { svg[$0] }.joined() + "</defs>")
        }
        for s in d.shapes {
            if let fill = s.fill, let loop = DrawingShapes.region(s) {
                parts.append("<path d=\"\(poly(loop, close: true))\" fill=\"\(shades(fill).light)\" fill-opacity=\"\(DrawingShapes.fillOpacity(dark: false))\"/>")
            }
            if s.size > 0 {
                let closed = DrawingShapes.isClosed(s.kind)
                parts.append("<path d=\"\(DrawingShapes.outline(s).map { poly($0) }.joined())\" fill=\"none\" stroke=\"\(shades(s.color).light)\" stroke-width=\"\(fmt(s.size))\" stroke-linecap=\"\(closed ? "butt" : "round")\" stroke-linejoin=\"\(closed ? "miter" : "round")\"/>")
            }
        }
        for stroke in d.strokes {
            let color = shades(stroke.color).light
            if stroke.tool == "pencil" {
                // Graphite: each run a soft line and its grain (DrawingStyles.swift, server/drawings.py pencil_svg).
                let (dot, runs) = pencilRuns(stroke)
                var group = "<g fill=\"none\" stroke=\"\(color)\" stroke-linejoin=\"round\">"
                if let dot {
                    group += "<circle cx=\"\(fmt(dot.x))\" cy=\"\(fmt(dot.y))\" r=\"\(fmt(max(dot.r, 0.5)))\" fill=\"\(color)\" fill-opacity=\"\(fmt2(dot.alpha * 0.8))\" stroke=\"none\"/>"
                }
                for run in runs {
                    group += "<path d=\"\(smooth(run.points))\" stroke-width=\"\(fmt2(run.width))\" stroke-opacity=\"\(fmt2(run.alpha * pencilBase))\" stroke-linecap=\"round\"/>"
                    for grain in pencilGrain {
                        group += "<path d=\"\(smooth(beside(run.points, grain.side * run.width)))\" stroke-width=\"\(fmt2(run.width * grain.width))\" "
                            + "stroke-opacity=\"\(fmt2(run.alpha * grain.alpha))\" stroke-dasharray=\"\(grain.dashes.map(fmt2).joined(separator: " "))\"/>"
                    }
                }
                parts.append(group + "</g>")
                continue
            }
            let opacity = stroke.tool == "marker" ? " opacity=\"0.35\"" : ""
            var group = "<g fill=\"none\" stroke=\"\(color)\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(opacity)>"
            // A dashed or dotted line, as its pieces.
            for piece in pieces(stroke) {
                let (dot, runs) = runs(piece)
                if let dot { group += "<circle cx=\"\(fmt(dot.x))\" cy=\"\(fmt(dot.y))\" r=\"\(fmt(max(dot.r, 0.5)))\" fill=\"\(color)\" stroke=\"none\"/>" }
                for run in runs { group += "<path d=\"\(smooth(run.points))\" stroke-width=\"\(fmt(run.width))\"/>" }
            }
            parts.append(group + "</g>")
        }
        // Tape over everything, down.
        for t in d.tapes {
            let look = "d=\"\(poly(DrawingTape.line(t)))\" fill=\"none\" stroke-width=\"\(fmt(t.size))\" stroke-linecap=\"butt\" stroke-linejoin=\"round\""
            parts.append("<path \(look) stroke=\"\(shades(t.color).light)\"/>")
            if !t.pattern.isEmpty { parts.append("<path \(look) stroke=\"url(#wol-tape-\(t.pattern))\"/>") }
        }
        return parts.joined() + "</svg>"
    }
}
