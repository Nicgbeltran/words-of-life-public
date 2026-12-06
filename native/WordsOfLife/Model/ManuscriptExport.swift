import Foundation

// A manuscript's exports (lane w1-writing): Markdown with `[^n]` footnotes, HTML for the Study
// document's print path (Print or Save as PDF, footnotes under "Footnotes" at the end), and a Word
// document (.docx) with real Word footnotes and Heading 1–3, as a stored ZIP written here. The one
// export writer for long writing: lanes studies and lesson call this, never a third writer.

enum ManuscriptExport {
    // MARK: The text, read as blocks and runs

    enum Block: Equatable {
        case heading(Int, String)
        case quote(String)
        case paragraph(String)
    }

    struct Run: Equatable {
        var text: String
        var bold = false
        var italic = false
        /// A footnote marker: its number.
        var footnote: Int?
    }

    /// Headings, block quotes and paragraphs (a blank line between paragraphs; a single newline is a
    /// line break inside one).
    static func blocks(_ body: String) -> [Block] {
        var out: [Block] = [], lines: [String] = [], quoting = false
        func flush() {
            guard !lines.isEmpty else { return }
            let text = lines.joined(separator: "\n")
            out.append(quoting ? .quote(text) : .paragraph(text))
            lines = []
        }
        for raw in body.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); quoting = false; continue }
            if let m = ManuscriptFootnotes.heading.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                flush(); quoting = false
                out.append(.heading(m.range(at: 1).length, (line as NSString).substring(with: m.range(at: 2))))
                continue
            }
            let isQuote = line.hasPrefix(">")
            if isQuote != quoting { flush(); quoting = isQuote }
            lines.append(isQuote ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line)
        }
        flush()
        return out
    }

    /// `**bold**`, `*italic*` and `[^n]` markers as runs (numbers from `numbers`, by key).
    static func runs(_ text: String, numbers: [String: Int]) -> [Run] {
        var out: [Run] = [], current = "", bold = false, italic = false
        let chars = Array(text)
        var i = 0
        func push() { if !current.isEmpty { out.append(Run(text: current, bold: bold, italic: italic)); current = "" } }
        while i < chars.count {
            if chars[i] == "[", i + 1 < chars.count, chars[i + 1] == "^", let close = chars[(i + 2)...].firstIndex(of: "]") {
                let key = String(chars[(i + 2)..<close])
                if let n = numbers[key] { push(); out.append(Run(text: "", footnote: n)); i = close + 1; continue }
            }
            if chars[i] == "*", i + 1 < chars.count, chars[i + 1] == "*" { push(); bold.toggle(); i += 2; continue }
            // A lone * (as in 5 * 3) stays a star: italic opens only on a * before a word with a
            // closing * after it, as Markdown has it.
            if chars[i] == "*", italic || (i + 1 < chars.count && !chars[i + 1].isWhitespace && Self.closingStar(chars, after: i)) {
                push(); italic.toggle(); i += 1; continue
            }
            current.append(chars[i]); i += 1
        }
        push()
        return out
    }

    /// A single * later in the run (not one of a ** pair).
    static func closingStar(_ chars: [Character], after i: Int) -> Bool {
        var j = i + 1
        while j < chars.count {
            if chars[j] == "*" {
                if j + 1 < chars.count, chars[j + 1] == "*" { j += 2; continue }
                return true
            }
            j += 1
        }
        return false
    }

    /// The text and footnotes, numbered in reading order.
    static func numbered(body: String, footnotes: [ManuscriptFootnote]) -> (body: String, footnotes: [ManuscriptFootnote], numbers: [String: Int]) {
        let n = ManuscriptFootnotes.renumbered(body: body, footnotes: footnotes)
        var numbers: [String: Int] = [:]
        for f in n.footnotes { numbers[f.key] = Int(f.key) }
        return (n.body, n.footnotes, numbers)
    }

    // MARK: Markdown

    static func markdown(title: String, body: String, footnotes: [ManuscriptFootnote]) -> String {
        var text = "# " + title + "\n\n" + ManuscriptFootnotes.markdown(body: body, footnotes: footnotes) + "\n"
        if footnotes.contains(where: \.isNASB95), ManuscriptFootnotes.live(footnotes, in: body).contains(where: \.isNASB95) {
            text += "\n---\n\n" + StudyDocument.copyright + "\n"
        }
        return text
    }

    // MARK: HTML (Print or Save as PDF)

    static func html(title: String, body: String, footnotes: [ManuscriptFootnote]) -> String {
        let h = StudyDocument.html
        let n = numbered(body: body, footnotes: footnotes)
        func inline(_ text: String) -> String {
            runs(text, numbers: n.numbers).map { r in
                if let f = r.footnote { return "<sup>\(f)</sup>" }
                var s = h(r.text).replacingOccurrences(of: "\n", with: "<br>")
                if r.italic { s = "<i>\(s)</i>" }
                if r.bold { s = "<b>\(s)</b>" }
                return s
            }.joined()
        }
        var parts = ["<html><head><meta charset=\"utf-8\"><style>body{font-family:Georgia,serif;font-size:12pt;color:#1f2a25;line-height:1.45}h1{font-size:20pt}h2{font-size:16pt}h3{font-size:13pt}blockquote{margin:10pt 0 10pt 18pt;padding-left:10pt;border-left:2pt solid #b9b2a3}.footnotes{font-size:10pt}.small{font-size:9pt;color:#555}</style></head><body>",
                     "<h1>\(h(title))</h1>"]
        for block in blocks(n.body) {
            switch block {
            case .heading(let level, let text): parts.append("<h\(level + 1)>\(inline(text))</h\(level + 1)>")
            case .quote(let text): parts.append("<blockquote>\(inline(text))</blockquote>")
            case .paragraph(let text): parts.append("<p>\(inline(text))</p>")
            }
        }
        if !n.footnotes.isEmpty {
            parts.append("<h2>Footnotes</h2><ol class=\"footnotes\">")
            for f in n.footnotes {
                let p = f.sourceParts
                let line = [h(p.author), p.work.isEmpty ? "" : "<i>\(h(p.work))</i>", h(p.place)].filter { !$0.isEmpty }.joined(separator: ", ")
                parts.append("<li>\(line)</li>")
            }
            parts.append("</ol>")
        }
        if n.footnotes.contains(where: \.isNASB95) { parts.append("<hr><p class=\"small\">\(StudyDocument.copyright)</p>") }
        parts.append("</body></html>")
        return parts.joined(separator: "\n")
    }

    // MARK: Word (.docx)

    /// Escaped for XML 1.0, with the control characters it can't hold taken out (words pasted from a
    /// PDF often carry them, and Word refuses the whole file over one). Tab, line feed and carriage
    /// return stay.
    static func xml(_ s: String) -> String {
        let clean = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r" }))
        return clean.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func wordRuns(_ runs: [Run]) -> String {
        runs.map { r in
            if let f = r.footnote {
                return "<w:r><w:rPr><w:rStyle w:val=\"FootnoteReference\"/></w:rPr><w:footnoteReference w:id=\"\(f)\"/></w:r>"
            }
            let props = (r.bold ? "<w:b/>" : "") + (r.italic ? "<w:i/>" : "")
            let pieces = r.text.components(separatedBy: "\n").map { "<w:t xml:space=\"preserve\">\(xml($0))</w:t>" }
            return "<w:r>" + (props.isEmpty ? "" : "<w:rPr>\(props)</w:rPr>") + pieces.joined(separator: "<w:br/>") + "</w:r>"
        }.joined()
    }

    static let wordNS = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""

    /// The .docx package's parts, by path.
    static func docxParts(title: String, body: String, footnotes: [ManuscriptFootnote]) -> [(String, Data)] {
        let n = numbered(body: body, footnotes: footnotes)
        func para(_ style: String?, _ inner: String) -> String {
            "<w:p>" + (style.map { "<w:pPr><w:pStyle w:val=\"\($0)\"/></w:pPr>" } ?? "") + inner + "</w:p>"
        }
        var doc = [para("Title", wordRuns([Run(text: title)]))]
        for block in blocks(n.body) {
            switch block {
            case .heading(let level, let text): doc.append(para("Heading\(level)", wordRuns(runs(text, numbers: n.numbers))))
            case .quote(let text): doc.append(para("Quote", wordRuns(runs(text, numbers: n.numbers))))
            case .paragraph(let text): doc.append(para(nil, wordRuns(runs(text, numbers: n.numbers))))
            }
        }
        if n.footnotes.contains(where: \.isNASB95) { doc.append(para("FootnoteText", wordRuns([Run(text: StudyDocument.copyright)]))) }
        let document = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<w:document \(wordNS)><w:body>"
            + doc.joined() + "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>"
        var notes = ["<w:footnote w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>",
                     "<w:footnote w:type=\"continuationSeparator\" w:id=\"0\"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote>"]
        for f in n.footnotes {
            let p = f.sourceParts
            var runs: [Run] = []
            if !p.author.isEmpty { runs.append(Run(text: " " + p.author + (p.work.isEmpty && p.place.isEmpty ? "" : ", "))) }
            if !p.work.isEmpty { runs.append(Run(text: (p.author.isEmpty ? " " : "") + p.work, italic: true)); if !p.place.isEmpty { runs.append(Run(text: ", ")) } }
            if !p.place.isEmpty { runs.append(Run(text: (p.author.isEmpty && p.work.isEmpty ? " " : "") + p.place)) }
            notes.append("<w:footnote w:id=\"\(f.key)\"><w:p><w:pPr><w:pStyle w:val=\"FootnoteText\"/></w:pPr><w:r><w:rPr><w:rStyle w:val=\"FootnoteReference\"/></w:rPr><w:footnoteRef/></w:r>" + wordRuns(runs) + "</w:p></w:footnote>")
        }
        let footnotesXML = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<w:footnotes \(wordNS)>" + notes.joined() + "</w:footnotes>"
        func style(_ id: String, _ name: String, _ props: String, para: String = "", based: String = "Normal") -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:basedOn w:val=\"\(based)\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr>\(para)</w:pPr><w:rPr>\(props)</w:rPr></w:style>"
        }
        let styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<w:styles \(wordNS)>"
            + "<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Georgia\" w:hAnsi=\"Georgia\" w:cs=\"Georgia\"/><w:sz w:val=\"24\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"160\" w:line=\"300\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
            + "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>"
            + style("Title", "Title", "<w:b/><w:sz w:val=\"40\"/>", para: "<w:spacing w:after=\"240\"/>")
            + style("Heading1", "heading 1", "<w:b/><w:sz w:val=\"32\"/>", para: "<w:keepNext/><w:spacing w:before=\"240\" w:after=\"120\"/><w:outlineLvl w:val=\"0\"/>")
            + style("Heading2", "heading 2", "<w:b/><w:sz w:val=\"28\"/>", para: "<w:keepNext/><w:spacing w:before=\"200\" w:after=\"100\"/><w:outlineLvl w:val=\"1\"/>")
            + style("Heading3", "heading 3", "<w:b/><w:i/><w:sz w:val=\"24\"/>", para: "<w:keepNext/><w:spacing w:before=\"160\" w:after=\"80\"/><w:outlineLvl w:val=\"2\"/>")
            + style("Quote", "Quote", "<w:i/>", para: "<w:ind w:left=\"720\" w:right=\"720\"/>")
            + style("FootnoteText", "footnote text", "<w:sz w:val=\"20\"/>", para: "<w:spacing w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/>")
            + "<w:style w:type=\"character\" w:styleId=\"FootnoteReference\"><w:name w:val=\"footnote reference\"/><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr></w:style>"
            + "</w:styles>"
        let settings = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<w:settings \(wordNS)><w:footnotePr><w:footnote w:id=\"-1\"/><w:footnote w:id=\"0\"/></w:footnotePr></w:settings>"
        let types = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>"
            + "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>"
            + "<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/>"
            + "<Override PartName=\"/word/footnotes.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml\"/></Types>"
        let rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
        let docRels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
            + "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/>"
            + "<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes\" Target=\"footnotes.xml\"/></Relationships>"
        return [("[Content_Types].xml", Data(types.utf8)), ("_rels/.rels", Data(rels.utf8)), ("word/document.xml", Data(document.utf8)),
                ("word/_rels/document.xml.rels", Data(docRels.utf8)), ("word/styles.xml", Data(styles.utf8)),
                ("word/settings.xml", Data(settings.utf8)), ("word/footnotes.xml", Data(footnotesXML.utf8))]
    }

    static func docx(title: String, body: String, footnotes: [ManuscriptFootnote], date: Date = .now) -> Data {
        StoredZip.archive(docxParts(title: title, body: body, footnotes: footnotes), date: date)
    }

    /// A safe file name from a title.
    static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let name = title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Manuscript" : String(name.prefix(80))
    }
}

/// A ZIP archive with every file stored (not compressed), as a .docx may be: local headers, the
/// central directory and its end record, each file's CRC-32.
enum StoredZip {
    static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    static func archive(_ files: [(String, Data)], date: Date = .now) -> Data {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let d = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let dosTime = UInt16((d.hour ?? 0) << 11 | (d.minute ?? 0) << 5 | (d.second ?? 0) / 2)
        let dosDate = UInt16(max(0, (d.year ?? 1980) - 1980) << 9 | (d.month ?? 1) << 5 | (d.day ?? 1))
        var out = Data(), central = Data()
        func u16(_ v: UInt16, _ to: inout Data) { var x = v.littleEndian; withUnsafeBytes(of: &x) { to.append(contentsOf: $0) } }
        func u32(_ v: UInt32, _ to: inout Data) { var x = v.littleEndian; withUnsafeBytes(of: &x) { to.append(contentsOf: $0) } }
        for (name, data) in files {
            let nameData = Data(name.utf8), crc = crc32(data), offset = UInt32(out.count)
            u32(0x04034b50, &out); u16(20, &out); u16(0x0800, &out); u16(0, &out); u16(dosTime, &out); u16(dosDate, &out)
            u32(crc, &out); u32(UInt32(data.count), &out); u32(UInt32(data.count), &out); u16(UInt16(nameData.count), &out); u16(0, &out)
            out.append(nameData); out.append(data)
            u32(0x02014b50, &central); u16(20, &central); u16(20, &central); u16(0x0800, &central); u16(0, &central)
            u16(dosTime, &central); u16(dosDate, &central); u32(crc, &central); u32(UInt32(data.count), &central); u32(UInt32(data.count), &central)
            u16(UInt16(nameData.count), &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central); u32(0, &central)
            u32(offset, &central); central.append(nameData)
        }
        let start = UInt32(out.count)
        out.append(central)
        u32(0x06054b50, &out); u16(0, &out); u16(0, &out); u16(UInt16(files.count), &out); u16(UInt16(files.count), &out)
        u32(UInt32(central.count), &out); u32(start, &out); u16(0, &out)
        return out
    }
}
