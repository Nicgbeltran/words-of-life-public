import Foundation

/// An EPUB a person adds (lane own-books): its spine in order, each chapter's XHTML read into the
/// books file's blocks, its title and author from the package. An EPUB is a ZIP, and the app had
/// only a ZIP writer (ManuscriptExport), so a small reader is here: the central directory, stored
/// and deflated entries. A book with protected (DRM) text is refused, saying why.
enum OwnBookEPUB {
    static func read(_ data: Data, fallbackTitle: String, context: OwnBookReader.Context,
                     progress: (Double) -> Void) throws -> OwnBookReader.Book {
        guard let zip = Zip(data) else { throw OwnBookReader.Failure.unreadable }
        if let encryption = zip.text("META-INF/encryption.xml"), isProtected(encryption) { throw OwnBookReader.Failure.protected }
        guard let container = zip.text("META-INF/container.xml"),
              let opfPath = firstMatch(#"full-path\s*=\s*"([^"]+)""#, in: container),
              let opf = zip.text(opfPath) else { throw OwnBookReader.Failure.unreadable }
        let package = Package(opf)
        let base = (opfPath as NSString).deletingLastPathComponent
        var sections: [OwnBookReader.Section] = []
        let files = package.spine.compactMap { package.manifest[$0] }.filter { $0.type.contains("html") }
        for (i, file) in files.enumerated() {
            let path = base.isEmpty ? file.href : base + "/" + file.href
            guard let xhtml = zip.data(clean(path)) else { continue }
            var chapter = Chapter.read(xhtml)
            if chapter.title.isEmpty { chapter.title = files.count == 1 ? "Text" : "Part \(i + 1)" }
            for part in chapter.sections where !part.blocks.isEmpty || !part.title.isEmpty {
                let around = OwnBookReader.sectionPassage(part.title, context: context)
                let blocks = part.blocks.map { OwnBookReader.linked($0, context: context, around: around) }
                sections.append(OwnBookReader.Section(title: part.title, depth: part.depth, blocks: blocks))
            }
            progress(Double(i + 1) / Double(max(files.count, 1)))
        }
        // A cover or a title page alone, with no words, isn't a section.
        sections.removeAll { $0.blocks.isEmpty && $0.depth > 0 }
        guard sections.contains(where: { !$0.blocks.isEmpty }) else { throw OwnBookReader.Failure.empty }
        let title = package.title.isEmpty ? fallbackTitle : package.title
        return OwnBookReader.Book(title: title, author: package.author, kind: .epub, sections: sections,
                                  split: .headings, pages: 0, warnings: [])
    }

    /// An encryption.xml that encrypts more than fonts (font obfuscation is common and harmless).
    static func isProtected(_ xml: String) -> Bool {
        let refs = matches(#"URI\s*=\s*"([^"]+)""#, in: xml)
        return refs.contains { uri in
            let lower = uri.lowercased()
            return !(lower.hasSuffix(".otf") || lower.hasSuffix(".ttf") || lower.hasSuffix(".woff") || lower.hasSuffix(".woff2"))
        }
    }

    /// "OEBPS/../Text/ch1.xhtml" → "Text/ch1.xhtml"; percent-escapes undone.
    static func clean(_ path: String) -> String {
        var parts: [String] = []
        for piece in (path.removingPercentEncoding ?? path).split(separator: "/") {
            if piece == ".." { _ = parts.popLast() } else if piece != "." { parts.append(String(piece)) }
        }
        return parts.joined(separator: "/")
    }

    static func firstMatch(_ pattern: String, in text: String) -> String? { matches(pattern, in: text).first }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            $0.numberOfRanges > 1 ? ns.substring(with: $0.range(at: 1)) : nil
        }
    }

    // MARK: The package (OPF)

    struct Package {
        struct Item { var href: String; var type: String }
        var title = ""
        var author = ""
        var manifest: [String: Item] = [:]
        var spine: [String] = []

        init(_ opf: String) {
            let parser = XMLParser(data: Data(opf.utf8))
            let delegate = OPFReader()
            parser.delegate = delegate
            parser.shouldProcessNamespaces = true
            parser.parse()
            title = delegate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            author = delegate.creators.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                .joined(separator: " and ")
            manifest = delegate.manifest
            spine = delegate.spine
        }
    }

    private final class OPFReader: NSObject, XMLParserDelegate {
        var title = ""
        var creators: [String] = []
        var manifest: [String: Package.Item] = [:]
        var spine: [String] = []
        private var inTitle = false, inCreator = false, sawTitle = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            switch name {
            case "title" where !sawTitle: inTitle = true
            case "creator": inCreator = true; creators.append("")
            case "item":
                if let id = attributes["id"], let href = attributes["href"] {
                    manifest[id] = Package.Item(href: href, type: attributes["media-type"] ?? "")
                }
            case "itemref":
                if let id = attributes["idref"], attributes["linear"] != "no" { spine.append(id) }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTitle { title += string }
            if inCreator, !creators.isEmpty { creators[creators.count - 1] += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "title", inTitle { inTitle = false; sawTitle = true }
            if name == "creator" { inCreator = false }
        }
    }

    // MARK: A chapter (XHTML)

    struct Chapter {
        struct Part { var title: String; var depth: Int; var blocks: [OwnBookReader.Draft] }
        var title = ""
        var sections: [Part] = []

        /// Its headings: the first h1/h2 names the chapter; each later h1/h2 starts a section, an
        /// h3–h6 is a heading inside one. Paragraphs, quotes and list items are paragraphs; an
        /// aside or a footnote block is the edition's note; em/i are italics.
        static func read(_ xhtml: Data) -> Chapter {
            let reader = XHTMLReader()
            let parser = XMLParser(data: tidy(xhtml))
            parser.delegate = reader
            parser.shouldResolveExternalEntities = false
            parser.parse()
            reader.flush()
            var chapter = Chapter()
            chapter.sections = reader.parts
            chapter.title = reader.parts.first?.title ?? reader.documentTitle
            if chapter.sections.first?.title.isEmpty ?? false { chapter.sections[0].title = chapter.title.isEmpty ? reader.documentTitle : chapter.title }
            if chapter.title.isEmpty { chapter.title = reader.documentTitle }
            if chapter.sections.first?.title.isEmpty ?? false { chapter.sections[0].title = chapter.title }
            return chapter
        }

        /// HTML entities XMLParser doesn't know (an XHTML file without its DTD), as characters.
        static func tidy(_ data: Data) -> Data {
            guard var text = String(data: data, encoding: .utf8) else { return data }
            let entities = ["&nbsp;": " ", "&mdash;": "—", "&ndash;": "–", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“",
                            "&rdquo;": "”", "&hellip;": "…", "&copy;": "©", "&shy;": ""]
            for (entity, char) in entities { text = text.replacingOccurrences(of: entity, with: char) }
            return Data(text.utf8)
        }
    }

    private final class XHTMLReader: NSObject, XMLParserDelegate {
        var parts: [Chapter.Part] = []
        var documentTitle = ""
        private var inHeadTitle = false
        private var heading: (level: Int, text: String)?
        private var block: OwnBookReader.Draft?
        private var italicDepth = 0
        private var noteDepth = 0
        private var skipDepth = 0
        private var italicStart = 0

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            let tag = name.lowercased()
            if skipDepth > 0 { skipDepth += 1; return }
            switch tag {
            case "title": inHeadTitle = true
            case "script", "style": skipDepth = 1
            case "h1", "h2", "h3", "h4", "h5", "h6":
                flush()
                heading = (Int(tag.dropFirst()) ?? 1, "")
            case "p", "li", "blockquote", "dd", "dt", "pre":
                flush()
                block = OwnBookReader.Draft(kind: noteDepth > 0 ? "n" : "p", text: "", italics: [])
            case "aside", "footer":
                flush(); noteDepth += 1
            case "em", "i", "cite":
                italicDepth += 1
                if italicDepth == 1 { italicStart = ((block?.text ?? "") as NSString).length }
            case "br":
                append(" ")
            default:
                let type = (attributes["epub:type"] ?? attributes["type"] ?? "") + " " + (attributes["class"] ?? "")
                if type.contains("footnote") || type.contains("endnote") { flush(); noteDepth += 1 }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if skipDepth > 0 { return }
            if inHeadTitle { documentTitle += string; return }
            if heading != nil { heading!.text += string; return }
            append(string)
        }

        private func append(_ string: String) {
            if block == nil { block = OwnBookReader.Draft(kind: noteDepth > 0 ? "n" : "p", text: "", italics: []) }
            let collapsed = string.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            if block!.text.isEmpty || block!.text.hasSuffix(" ") {
                block!.text += collapsed.drop { $0 == " " }
            } else {
                block!.text += collapsed
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let tag = name.lowercased()
            if skipDepth > 0 { skipDepth -= 1; return }
            switch tag {
            case "title": inHeadTitle = false; documentTitle = documentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            case "h1", "h2", "h3", "h4", "h5", "h6":
                guard let h = heading else { return }
                heading = nil
                let text = h.text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                if h.level <= 2 {
                    if let last = parts.last, last.blocks.isEmpty, !last.title.isEmpty, h.level == 2 || last.depth == 0 {
                        // "Chapter 3" then "The Law": one title.
                        parts[parts.count - 1].title += ": " + text
                    } else {
                        parts.append(Chapter.Part(title: text, depth: parts.isEmpty ? 0 : (h.level == 1 ? 0 : 1), blocks: []))
                    }
                } else {
                    ensurePart()
                    parts[parts.count - 1].blocks.append(OwnBookReader.Draft(kind: "h", text: text, italics: []))
                }
            case "p", "li", "blockquote", "dd", "dt", "pre": flush()
            case "aside", "footer": flush(); noteDepth = max(0, noteDepth - 1)
            case "em", "i", "cite":
                if italicDepth == 1, var b = block {
                    let end = (b.text as NSString).length
                    if end > italicStart { b.italics.append(NSRange(location: italicStart, length: end - italicStart)) }
                    block = b
                }
                italicDepth = max(0, italicDepth - 1)
            default: break
            }
        }

        private func ensurePart() {
            if parts.isEmpty { parts.append(Chapter.Part(title: "", depth: 0, blocks: [])) }
        }

        func flush() {
            guard let b = block else { return }
            block = nil
            let trimmed = b.text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            ensurePart()
            var kept = b
            kept.text = trimmed
            let cut = (b.text as NSString).length - ((b.text.drop { $0 == " " }) as Substring).utf16.count
            if cut > 0 { kept.italics = kept.italics.map { NSRange(location: max(0, $0.location - cut), length: $0.length) } }
            let length = (kept.text as NSString).length
            kept.italics = kept.italics.compactMap { r in
                let end = min(NSMaxRange(r), length)
                return end > r.location ? NSRange(location: r.location, length: end - r.location) : nil
            }
            parts[parts.count - 1].blocks.append(kept)
        }
    }

    // MARK: ZIP

    /// The entries of a ZIP: names to their bytes, read when asked (stored or deflated).
    struct Zip {
        private let data: Data
        private var entries: [String: (offset: Int, method: Int, compressed: Int, size: Int)] = [:]

        init?(_ data: Data) {
            self.data = data
            let bytes = [UInt8](data)
            guard bytes.count >= 22 else { return nil }
            // The end of the central directory: its signature within the last 64 KB.
            var eocd = -1
            var i = bytes.count - 22
            let floor = max(0, bytes.count - 65_557)
            while i >= floor {
                if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
                i -= 1
            }
            guard eocd >= 0 else { return nil }
            func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
            func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
            let count = u16(eocd + 10)
            var at = u32(eocd + 16)
            for _ in 0..<count {
                guard at + 46 <= bytes.count, u32(at) == 0x0201_4B50 else { return nil }
                let method = u16(at + 10), compressed = u32(at + 20), size = u32(at + 24)
                let nameLength = u16(at + 28), extra = u16(at + 30), comment = u16(at + 32), local = u32(at + 42)
                guard at + 46 + nameLength <= bytes.count else { return nil }
                let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
                // The local header's own name and extra lengths say where the bytes start.
                if local + 30 <= bytes.count {
                    let start = local + 30 + u16(local + 26) + u16(local + 28)
                    entries[name] = (start, method, compressed, size)
                }
                at += 46 + nameLength + extra + comment
            }
        }

        func data(_ name: String) -> Data? {
            guard let e = entries[name] ?? entries.first(where: { $0.key.lowercased() == name.lowercased() })?.value,
                  e.offset + e.compressed <= data.count else { return nil }
            let raw = data.subdata(in: (data.startIndex + e.offset)..<(data.startIndex + e.offset + e.compressed))
            switch e.method {
            case 0: return raw
            case 8: return try? (raw as NSData).decompressed(using: .zlib) as Data
            default: return nil
            }
        }

        func text(_ name: String) -> String? { data(name).flatMap { String(data: $0, encoding: .utf8) } }
    }
}
