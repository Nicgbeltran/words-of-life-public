import Foundation

extension ClippingSource {
    static func commentary(_ comment: OpenLibrary.Comment, source: OpenLibrary.Source, book: String, chapter: Int) -> Self {
        if let link = comment.sermon {
            return Self(kind: "sermon", resource: "sermons:spurgeon", title: link.title, author: "Charles Spurgeon",
                        place: link.line, key: link.label.isEmpty ? "title:" + link.title : link.label.replacingOccurrences(of: "No. ", with: ""),
                        paragraph: link.at ?? 0,
                        related: ClippingPassage(book: book, chapter: chapter, start: max(1, comment.verse), end: max(1, comment.last)))
        }
        return commentary(source: source.id, title: source.name, book: book, chapter: chapter, start: comment.verse, end: comment.last)
    }
    static func commentary(source: String, title: String, book: String, chapter: Int, start: Int, end: Int) -> Self {
        Self(kind: "commentary", resource: "commentary:" + source, title: title,
             place: Quotation.place(book: book, chapter: chapter, verse: start, last: end),
             key: book, number: chapter, paragraph: max(1, start),
             related: ClippingPassage(book: book, chapter: chapter, start: max(1, start), end: end >= 999 ? max(1, start) : max(max(1, start), end)))
    }
    static func vault(_ doc: VaultData.Card, paragraph: Int = 0) -> Self {
        Self(kind: "vault", resource: "vault:" + doc.collection, title: doc.title, author: doc.author ?? "",
             place: doc.path + " · paragraph \(paragraph + 1)", key: doc.path, paragraph: paragraph)
    }
    static func sermon(_ card: Sermons.Card, paragraph: Int = 0) -> Self {
        Self(kind: "sermon", resource: "sermons:spurgeon", title: card.title, author: "Charles Spurgeon",
             place: card.label + " · paragraph \(paragraph + 1)", key: card.label.isEmpty ? "title:" + card.title : card.label.replacingOccurrences(of: "No. ", with: ""), paragraph: paragraph)
    }
}

extension AppModel {
    /// A clipping quotes the displayed text; NASB95 annotation anchors deliberately serve a
    /// different purpose when another translation is on the page.
    func selectedClippingSource() -> ClippingSource? {
        if let session = surface { return session.selectedAnchor().map(clippingSource) }
        guard let chapter, let selection else { return nil }
        let displayed = pageChapter(chapter)
        guard var anchor = try? StudyActions.anchor(in: displayed, start: selection.start, end: selection.end,
                                                  startOffset: selection.startOffset, endOffset: selection.endOffset) else { return nil }
        anchor.resource = shownBible?.source.id ?? Self.studyBible
        var source = clippingSource(anchor)
        source.title = shownBible?.source.name ?? Self.studyBible
        source.place = anchor.reference + " " + (shownBible?.source.short ?? Self.studyBible)
        return source
    }
    func clippingSource(_ anchor: Anchor) -> ClippingSource {
        let session = surface
        let source = ClippingSource(resource: anchor.resource,
            title: session?.info?.title ?? session?.page?.bookTitle ?? anchor.resource,
            author: session?.info?.author ?? "", place: session?.page?.title ?? anchor.reference, anchor: anchor)
        var value = source
        if anchor.isScripture {
            value.place = anchor.reference
            value.related = ClippingPassage(book: anchor.book, chapter: anchor.chapter, start: anchor.start, end: anchor.end)
        } else if let page = session?.page, let p = page.passage(at: anchor.start),
                  p.endChapter == nil {
            value.related = ClippingPassage(book: p.book, chapter: p.chapter, start: p.verse ?? 1, end: p.endVerse ?? p.verse ?? 1)
        }
        return value
    }
    func clippingArticleSource(_ id: Int, title: String, work: String, source: String) -> ClippingSource? {
        var key: String?
        openLibrary.query("SELECT key FROM articles WHERE id=?", [id]) { key = $0.text(0) }
        return key.map { ClippingSource(kind: "article", resource: "library:" + source, title: work, place: title, key: $0) }
    }
    /// All routes use the saved reference, and report missing reference files honestly. Opening
    /// a source never replaces the live note or drawing editor.
    @discardableResult func openClippingSource(_ source: ClippingSource, excerpt: String? = nil) -> Bool {
        func missing() -> Bool { problem = "This clipping's source or place isn't on this device. Its saved words are still here."; return false }
        switch source.kind {
        case "anchor":
            guard let a = source.anchor else { return missing() }
            if a.isScripture {
                if a.resource == Self.studyBible {
                    guard library.chapter(a.book, a.chapter) != nil else { return missing() }
                } else {
                    guard openLibrary.bibleChapter(book: a.book, chapter: a.chapter, source: a.resource) != nil else { return missing() }
                }
                readBible(a.resource)
                surface = nil
                show(PassageRef(book: a.book, chapter: a.chapter, verse: a.start, endVerse: a.end))
                selection = Selection(start: a.start, end: a.end, startOffset: a.startOffset, endOffset: a.endOffset)
                revealToken += 1
            } else {
                guard let page = Reading.PageID(anchor: a), let shown = shelf.page(page), Reading.locate(a, in: shown) != nil else { return missing() }
                revealInBook(a)
            }
        case "commentary":
            guard let id = Reading.BookID(resource: source.resource) else { return missing() }
            let pageID = Reading.PageID(book: id, key: source.key, number: source.number)
            guard let page = shelf.page(pageID), let paragraph = source.commentaryParagraph(in: page, excerpt: excerpt) else { return missing() }
            openBook(id, page: pageID, paragraph: paragraph)
        case "vault":
            guard let id = vault.documentID(path: source.key) else { return missing() }
            // For a transcript the time field has a different meaning from a paragraph index.
            // The explicit block locator below opens any kind of vault document at its block.
            var block = source.paragraph
            if let excerpt, let doc = vault.document(id) {
                let blocks = VaultText.blocks(doc.body)
                let words = blocks.map { candidate -> String in
                    if case .paragraph(let words, _) = candidate { return words }; return ""
                }
                guard let found = Self.clippingBlock(saved: block, excerpt: excerpt, words: words) else { return ambiguous() }
                block = found
            }
            vaultOpening = .init(id: id, at: nil, clippingBlock: block)
        case "sermon":
            let id: Int?
            if source.key.hasPrefix("title:") {
                let title = String(source.key.dropFirst("title:".count))
                let matches = sermons.search(title, limit: 100).results.filter { $0.title == title }
                id = matches.count == 1 ? matches.first?.id : nil
            } else { id = sermons.find(number: source.key) }
            guard let id else { return missing() }
            var block = source.paragraph
            if let excerpt, let sermon = sermons.sermon(id) {
                guard let found = Self.clippingBlock(saved: block, excerpt: excerpt, words: sermon.blocks.map(\.plain)) else { return ambiguous() }
                block = found
            }
            libraryOpening = .sermon(id, at: block)
        case "article":
            guard let id = openLibrary.articleID(source: String(source.resource.dropFirst("library:".count)), key: source.key) else { return missing() }
            libraryOpening = .article(id)
        case "language":
            guard let entry = openLibrary.languageEntry(source: String(source.resource.dropFirst("library:".count)), key: source.key) else { return missing() }
            libraryOpening = .language(entry.id, anchor: nil)
        case "lexicon":
            let work = String(source.resource.dropFirst("library:".count))
            guard let word = reference.wordStudy(source.key, order: bookOrder),
                  work == "step" ? word.entry?.definition.isEmpty == false : openLibrary.lexicons(strong: source.key).contains(where: { $0.source.id == work }) else { return missing() }
            studyingAt = nil
            studying = ReferenceData.Item(kind: .word, id: source.key, name: source.place, clippingSource: work)
        default: return missing()
        }
        return true
    }
    private func ambiguous() -> Bool {
        problem = "This clipping's words moved or occur in more than one place. Its saved words are still here; open the source and choose the place."
        return false
    }
    static func clippingBlock(saved: Int, excerpt: String, words: [String]) -> Int? {
        let matches = clippingMatches(excerpt: excerpt, words: words)
        if matches.contains(saved) { return saved }
        return matches.count == 1 ? matches.first : nil
    }
    /// Use the reader's plain text for both sides. Joining adjacent blocks handles excerpts
    /// assembled from an entry's paragraphs without moving a repeated excerpt to an earlier
    /// block. Empty blocks separate entries/headings; matches report their actual first block.
    nonisolated static func clippingMatches(excerpt: String, words: [String]) -> [Int] {
        func plain(_ text: String) -> String {
            NoteFilter.fold(Reading.inline(text, books: []).text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let needle = plain(excerpt)
        guard !needle.isEmpty else { return [] }
        var result = Set<Int>(), text = "", starts: [(index: Int, offset: Int)] = []
        func collect() {
            let haystack = text as NSString
            var offset = 0
            while offset < haystack.length {
                var match = haystack.range(of: needle, range: NSRange(location: offset, length: haystack.length - offset))
                // An excerpt kept while its source was read in the wrong encoding (ReplacementMatch).
                if match.location == NSNotFound, ReplacementMatch.holds(needle) { match = ReplacementMatch.range(of: needle, in: haystack, from: offset) }
                if match.location == NSNotFound { break }
                if let first = starts.last(where: { $0.offset <= match.location }) { result.insert(first.index) }
                offset = match.location + 1
            }
        }
        for (index, value) in words.enumerated() {
            let value = plain(value)
            if value.isEmpty { collect(); text = ""; starts = []; continue }
            if !text.isEmpty { text += " " }
            starts.append((index, (text as NSString).length)); text += value
        }
        collect()
        return result.sorted()
    }
}

extension ClippingSource {
    func commentaryParagraph(in page: Reading.Page, excerpt: String?) -> Int? {
        let rows = page.paragraphs
        if let excerpt {
            // Entry coverage narrows equal excerpts before any chapter overview can win.
            let matches = AppModel.clippingMatches(excerpt: excerpt, words: rows.map { row -> String in
                row.kind == .text ? row.text : ""
            })
            let exact = matches.filter { rows[$0].on?.verse == paragraph }
            if exact.count == 1 { return exact[0] + 1 }
            if matches.count == 1 { return matches[0] + 1 }
            return nil
        }
        let exact = rows.firstIndex { $0.kind == .text && $0.on?.verse == paragraph }
        return exact.map { $0 + 1 } ?? page.paragraph(for: PassageRef(book: key, chapter: number, verse: paragraph))
    }
}

// Optional source metadata has explicit decoding defaults, so Claude needs only the locator's
// meaningful fields. Default property values alone do not make Codable fields optional.
extension ClippingSource {
    private enum SourceKeys: String, CodingKey { case kind, resource, title, author, place, anchor, key, number, paragraph, related }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: SourceKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "anchor"
        resource = try c.decode(String.self, forKey: .resource)
        title = try c.decode(String.self, forKey: .title)
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        place = try c.decodeIfPresent(String.self, forKey: .place) ?? ""
        anchor = try c.decodeIfPresent(Anchor.self, forKey: .anchor)
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 0
        paragraph = try c.decodeIfPresent(Int.self, forKey: .paragraph) ?? 0
        related = try c.decodeIfPresent(ClippingPassage.self, forKey: .related)
    }
}
