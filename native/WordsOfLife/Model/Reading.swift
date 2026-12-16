import CryptoKit
import Foundation

/// Books read the way Logos opens them (docs/native-plan.md, decision 44): a classic book
/// (books.sqlite3), one of your own books from the Obsidian vault (vault.sqlite3, a collection of
/// chapters), or a commentary read through, one chapter of the Bible a page. Each page is
/// paragraphs numbered from 1, as verses are, so a selection, a note or a highlight on a book is
/// an Anchor like one on Scripture: `resource` names the book ("book:institutes",
/// "vault:Desiring God (Piper)", "commentary:matthew-henry"), `book` and `chapter` the page, and
/// `start`, `end` and the offsets the exact words. They sync and back up as the Bible's do.
enum Reading {
    enum Kind: String, Codable, CaseIterable {
        case classic, vault, commentary, sermons
        /// A book outside the 66 in one of its texts (lane notes-outside-the-66): "other:DRA/TOB".
        case otherBook
        /// The start of an anchor's resource.
        var prefix: String {
            switch self {
            case .classic: "book"
            case .vault: "vault"
            case .commentary: "commentary"
            case .sermons: "sermons"
            case .otherBook: "other"
            }
        }
        var name: String {
            switch self {
            case .classic: "Classic books"
            case .vault: "Your books"
            case .commentary: "Commentaries"
            case .sermons: "Sermons"
            case .otherBook: "Books outside the 66"
            }
        }
    }

    /// A book: a classic book's id, a vault collection's name, a commentary's source id.
    struct BookID: Hashable, Codable, Identifiable {
        var kind: Kind
        var id: String

        init(kind: Kind, id: String) {
            self.kind = kind
            self.id = id
        }

        /// From an anchor's resource; nil for Scripture's ("NASB95") or anything else.
        init?(resource: String) {
            guard let colon = resource.firstIndex(of: ":") else { return nil }
            let prefix = String(resource[..<colon]), rest = String(resource[resource.index(after: colon)...])
            guard let kind = Kind.allCases.first(where: { $0.prefix == prefix }), !rest.isEmpty else { return nil }
            self.init(kind: kind, id: rest)
        }

        var resource: String { "\(kind.prefix):\(id)" }

        /// A book outside the 66 in one text: its id is the text's source id and the book's
        /// ("DRA/TOB", the Douay's Tobit).
        static func other(text: String, book: String) -> BookID { BookID(kind: .otherBook, id: "\(text)/\(book)") }

        /// The text and the book of a book outside the 66; nil for any other kind.
        var otherParts: (text: String, book: String)? {
            guard kind == .otherBook, let slash = id.firstIndex(of: "/") else { return nil }
            let text = String(id[..<slash]), book = String(id[id.index(after: slash)...])
            return text.isEmpty || book.isEmpty ? nil : (text, book)
        }
    }

    /// The page key of the words before a book outside the 66's first verse (Sirach's prologue):
    /// a page of its own before chapter 1, numbered 1 as a page so no anchor on it says chapter or
    /// verse 0 (which the archive and every anchor check refuse).
    static func prologueKey(_ book: String) -> String { book + ".prologue" }

    /// A page of a book: a classic book's section (by its place in the book, 1 for the first,
    /// which a rebuild of books.sqlite3 keeps, where the row ids change), a vault chapter (by its
    /// path in the vault), a commentary's chapter of the Bible.
    struct PageID: Hashable, Codable, Identifiable {
        var book: BookID
        /// An anchor's `book`: the classic book's id, the vault document's path, the Bible book.
        var key: String
        /// An anchor's `chapter`: the section's place, 1 for a vault document, the Bible chapter.
        var number: Int

        init(book: BookID, key: String, number: Int) {
            self.book = book
            self.key = key
            self.number = number
        }

        /// The page an anchor's words are on; nil for an anchor on Scripture.
        init?(anchor: Anchor) {
            guard let book = BookID(resource: anchor.resource) else { return nil }
            self.init(book: book, key: anchor.book, number: anchor.chapter)
        }

        var id: String { "\(book.resource)|\(key)|\(number)" }
    }

    /// A reference in a paragraph: where its words are (UTF-16, in the paragraph's text) and the
    /// passage it names.
    struct Link: Equatable {
        var range: NSRange
        var passage: PassageRef
    }

    /// A link out of a paragraph to a web page (a BibleProject episode's Listen link, lane listen-links):
    /// where its words are (UTF-16, in the paragraph's text) and the page.
    struct WebLink: Equatable {
        var range: NSRange
        var url: URL
    }

    /// One paragraph: its words exactly as anchors count them, how it's set, and the Scripture in it.
    struct Paragraph: Equatable {
        enum Kind: Equatable {
            case heading(Int)
            case text
            case quote
            case item(Int)
            /// The edition's note.
            case note
            /// A commentary entry's verses ("Verses 1–3"), before its words.
            case label
            /// A picture in your vault's book (its path in vault.sqlite3's images): no words to anchor.
            case picture(String)
            /// A verse of a book outside the 66, at the KJV Apocrypha's number (the paragraph's own
            /// number on the page), with the text's own number where it differs and a heading over it.
            /// The number and heading are drawn before the words, never part of them.
            case verse(Int, own: String?, heading: String?)
        }
        var kind: Kind
        var text: String
        var italics: [NSRange] = []
        var bold: [NSRange] = []
        var refs: [Link] = []
        /// The passage it speaks to: a commentary entry's verses.
        var on: PassageRef? = nil
        /// A classic book's block it was made from (section_refs count paragraphs by block).
        var block: Int? = nil
        /// Its links out to web pages, which open in the browser.
        var webs: [WebLink] = []
    }

    struct Page {
        var id: PageID
        var bookTitle: String
        var author: String
        var title: String
        /// The titles above it in the book, outermost first.
        var path: [String]
        var paragraphs: [Paragraph]
        var previous: PageID?
        var next: PageID?
        var credit: String
        var sha256: String
        /// A part with no words of its own (a classic book's "Book First"): its parts, to choose from.
        var parts: [ContentsRow] = []
        /// The passage the whole page is on (a sermon's text, a chapter titled "Exodus 1:1-14"): a
        /// linked Bible stays there while it's read, not moving to each verse quoted in passing.
        var on: PassageRef? = nil

        /// The page in the shape of a Bible chapter, paragraphs for verses, so anchors, highlights
        /// and erasing work on it as they do on Scripture (StudyActions).
        var asChapter: Library.Chapter {
            Library.Chapter(book: id.key, chapter: id.number, sha256: sha256,
                            verses: paragraphs.enumerated().map { Library.Verse(number: $0.offset + 1, text: $0.element.text, missing: false) })
        }

        func paragraph(_ n: Int) -> Paragraph? { paragraphs.indices.contains(n - 1) ? paragraphs[n - 1] : nil }

        /// Each source block's paragraph number (1-based, as anchors count them), for a page whose
        /// blocks are listed one by one (BookPage's section): one lookup per block, where the page
        /// was built again and searched for every block (lane speed-audit, fix 5). The first
        /// paragraph of a block stands for it.
        var paragraphByBlock: [Int: Int] {
            var found: [Int: Int] = [:]
            for (n, paragraph) in paragraphs.enumerated() {
                if let block = paragraph.block, found[block] == nil { found[block] = n + 1 }
            }
            return found
        }

        /// The passage paragraph `n` speaks to, for the Bible to follow: a commentary entry's
        /// verses, else the first reference in it, else the last one before it on the page.
        func passage(at n: Int) -> PassageRef? {
            guard !paragraphs.isEmpty else { return on }
            if let on, paragraphs.indices.contains(n - 1), paragraphs[n - 1].on == nil { return on }
            var i = min(max(n, 1), paragraphs.count)
            while i >= 1 {
                let p = paragraphs[i - 1]
                if let on = p.on { return on }
                if i == n, let first = p.refs.first { return first.passage }
                if i < n, let last = p.refs.last { return last.passage }
                i -= 1
            }
            // Nothing before it: the first reference on the page.
            return paragraphs.lazy.compactMap { $0.on ?? $0.refs.first?.passage }.first
        }

        /// The first paragraph on a passage (a commentary's entry on the verse, a reference to it).
        func paragraph(for passage: PassageRef) -> Int? {
            let verse = passage.verse ?? 1
            func covers(_ p: PassageRef) -> Bool {
                guard p.book == passage.book, p.chapter == passage.chapter else { return false }
                guard let start = p.verse else { return true }
                let end = p.endChapter != nil ? 999 : (p.endVerse ?? start)
                return start <= verse && verse <= end
            }
            if let i = paragraphs.firstIndex(where: { $0.on.map(covers) ?? false }) { return i + 1 }
            if let i = paragraphs.firstIndex(where: { $0.refs.contains { covers($0.passage) } }) { return i + 1 }
            if let on, covers(on) { return 1 }
            return nil
        }
    }

    struct BookInfo: Identifiable, Hashable {
        var id: BookID
        var title: String
        var author: String
        var group: String
        var pages: Int
        var words: Int
    }

    /// A line of a book's contents: a page to open, and how to list what's under it.
    struct ContentsRow: Identifiable, Hashable {
        var page: PageID?
        var title: String
        var children: Int
        /// What `contents(_:under:)` takes to list its parts.
        var under: String?
        var id: String { (page?.id ?? "") + "|" + title + "|" + (under ?? "") }
    }

    /// The text's fingerprint, kept on each anchor: when a rebuild changes a page, its notes find
    /// their words again by quote (`locate`).
    static func hash(_ paragraphs: [Paragraph]) -> String {
        let digest = SHA256.hash(data: Data(paragraphs.map(\.text).joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// An anchor on this page as the page is now: as it was made when the text hasn't changed,
    /// else its quote found again (the occurrence whose words before it match best). Nil when the
    /// words are gone.
    static func locate(_ a: Anchor, in page: Page) -> Anchor? {
        if a.sourceHash == page.sha256 { return a }
        let joined = page.paragraphs.map(\.text).joined(separator: "\n") as NSString
        guard !a.quote.isEmpty else { return nil }
        var best: (at: Int, score: Int)?
        // Exactly, and (a quote saved from a source read in the wrong encoding) also with U+FFFD standing
        // for one letter (ReplacementMatch): the best words before it win, an exact match on a tie, so a
        // copy of the old reading elsewhere on the page never takes the mark from its own place.
        for tolerant in ReplacementMatch.holds(a.quote) ? [false, true] : [false] {
            var from = 0
            while from < joined.length {
                let found = tolerant ? ReplacementMatch.range(of: a.quote, in: joined, from: from)
                    : joined.range(of: a.quote, options: [], range: NSRange(location: from, length: joined.length - from))
                guard found.location != NSNotFound else { break }
                let before = joined.substring(to: found.location)
                var score = 0
                for (x, y) in zip(before.reversed(), a.contextBefore.reversed()) { if x == y || y == "\u{FFFD}" { score += 1 } else { break } }
                if best == nil || score > best!.score { best = (found.location, score) }
                from = found.location + 1
            }
        }
        guard let at = best?.at else { return nil }
        // From a place in the joined text to (paragraph, offset).
        var starts: [Int] = [], running = 0
        for p in page.paragraphs { starts.append(running); running += p.text.utf16Length + 1 }
        func place(_ index: Int, end: Bool) -> (Int, Int) {
            var i = starts.lastIndex { $0 <= index } ?? 0
            if end, i > 0, starts[i] == index { i -= 1 }  // an end exactly at a paragraph's start is the end of the one before
            return (i + 1, min(index - starts[i], page.paragraphs[i].text.utf16Length))
        }
        let (sv, so) = place(at, end: false), (ev, eo) = place(at + (a.quote as NSString).length, end: true)
        var moved = a
        moved.start = sv
        moved.startOffset = so
        moved.end = ev
        moved.endOffset = eo
        moved.sourceHash = page.sha256
        return moved
    }

    /// Where words stand on a page with exactly the words either side that `a` was made with (its
    /// `contextBefore` and `contextAfter`, up to 32 letters of its own paragraph each, so where
    /// either is shorter the paragraph begins or ends there): each place's paragraph and UTF-16
    /// offset. Words across paragraphs have none.
    static func agreeingPlaces(_ a: Anchor, in page: Page) -> [(paragraph: Int, offset: Int)] {
        guard !a.quote.isEmpty, !a.quote.contains("\n") else { return [] }
        var found: [(paragraph: Int, offset: Int)] = []
        // Exactly, and else with U+FFFD in what was saved standing for one letter (ReplacementMatch).
        let tolerant = [a.quote, a.contextBefore, a.contextAfter].contains(where: ReplacementMatch.holds)
        for loose in tolerant ? [false, true] : [false] where found.isEmpty {
            for (i, p) in page.paragraphs.enumerated() {
                let text = p.text as NSString
                var from = 0
                while from < text.length {
                    let r = loose ? ReplacementMatch.range(of: a.quote, in: text, from: from)
                        : text.range(of: a.quote, options: [], range: NSRange(location: from, length: text.length - from))
                    guard r.location != NSNotFound else { break }
                    let before = text.substring(to: r.location), after = text.substring(from: NSMaxRange(r))
                    let agreesBefore = a.contextBefore.count < 32
                        ? (loose ? ReplacementMatch.equal(a.contextBefore, before) : before == a.contextBefore)
                        : (loose ? ReplacementMatch.hasSuffix(before, a.contextBefore) : before.hasSuffix(a.contextBefore))
                    let agreesAfter = a.contextAfter.count < 32
                        ? (loose ? ReplacementMatch.equal(a.contextAfter, after) : after == a.contextAfter)
                        : (loose ? ReplacementMatch.hasPrefix(after, a.contextAfter) : after.hasPrefix(a.contextAfter))
                    if agreesBefore && agreesAfter { found.append((i + 1, r.location)) }
                    from = r.location + 1
                }
            }
        }
        return found
    }

    /// Ink made on a book's page, ready to keep (lane Pen on books; Codex's plan reviews): where its
    /// word with the words either side is found elsewhere on the same page too, the context is let go,
    /// so if the page changes it is never placed on a copy that survived (it stays undrawn, kept).
    static func placeable(_ a: Anchor, in page: Page) -> Anchor {
        guard agreeingPlaces(a, in: page).count > 1 else { return a }
        var kept = a
        kept.contextBefore = ""
        kept.contextAfter = ""
        return kept
    }

    /// Where ink's word is on a book's page (lane Pen on books): as kept while the page is as it was
    /// written on; on a page whose text changed since, the one place whose words either side are
    /// exactly the ones it was made with (`agreeingPlaces`), else nil: the mark isn't drawn, and is
    /// kept, never put on other words (Codex's plan reviews: a short word like "the" is on a page
    /// many times, and a near match after a deletion is another sentence's). Ink kept with no
    /// context (`placeable`: there were copies) is placed only on the page it was written on.
    static func locateExactly(_ a: Anchor, in page: Page) -> Anchor? {
        if a.sourceHash == page.sha256 {
            guard page.paragraphs.indices.contains(a.start - 1), page.paragraphs.indices.contains(a.end - 1) else { return nil }
            return a
        }
        guard !(a.contextBefore.isEmpty && a.contextAfter.isEmpty) else { return nil }
        let places = agreeingPlaces(a, in: page)
        guard places.count == 1, let at = places.first else { return nil }
        var moved = a
        moved.start = at.paragraph
        moved.end = at.paragraph
        moved.startOffset = at.offset
        moved.endOffset = at.offset + (a.quote as NSString).length
        moved.sourceHash = page.sha256
        return moved
    }

    // MARK: Writing beside a book's paragraphs (lane Pen on books)

    /// The most of a paragraph's words a room or margin section keeps to find it again.
    static let writingQuote = 1000

    /// Where writing at paragraph `n` of a book's page stands: the page's hash, the paragraph's words
    /// and 32 letters of the paragraphs either side. A paragraph whose words are on the page more than
    /// once keeps no words (`quote` ""): if the page changes, its writing is never moved to a copy that
    /// survived (Codex's plan reviews); it shows after the page's last paragraph.
    static func writingAnchor(paragraph n: Int, in page: Page) -> WritingAnchor {
        let texts = page.paragraphs.map(\.text)
        func quote(_ text: String) -> String { String(text.prefix(writingQuote)) }
        let here = texts.indices.contains(n - 1) ? quote(texts[n - 1]) : ""
        let copies = texts.filter { quote($0) == here }.count
        return WritingAnchor(resource: page.id.book.resource, sourceHash: page.sha256, quote: copies == 1 ? here : "",
                             contextBefore: texts.indices.contains(n - 2) ? String(texts[n - 2].suffix(32)) : "",
                             contextAfter: texts.indices.contains(n) ? String(texts[n].prefix(32)) : "")
    }

    /// Every paragraph's `writingAnchor` at once (a page's spec takes them all; lane Pen on books).
    static func writingAnchors(in page: Page) -> [Int: WritingAnchor] {
        let texts = page.paragraphs.map { String($0.text.prefix(writingQuote)) }
        let copies = Dictionary(texts.map { ($0, 1) }, uniquingKeysWith: +)
        var anchors: [Int: WritingAnchor] = [:]
        for (i, text) in texts.enumerated() {
            anchors[i + 1] = WritingAnchor(resource: page.id.book.resource, sourceHash: page.sha256, quote: copies[text] == 1 ? text : "",
                                           contextBefore: i > 0 ? String(page.paragraphs[i - 1].text.suffix(32)) : "",
                                           contextAfter: i + 1 < texts.count ? String(page.paragraphs[i + 1].text.prefix(32)) : "")
        }
        return anchors
    }

    /// The paragraph writing anchored at `at` stands at on `page`: its own on the page it was written
    /// on; on a changed page the one paragraph with its words (and, when several have them, the one
    /// whose neighbours agree exactly); nil when there's none or no telling (it then shows after
    /// the page's last paragraph, under a label).
    static func paragraph(_ n: Int, anchoredAt at: WritingAnchor, in page: Page) -> Int? {
        if at.sourceHash == page.sha256 { return page.paragraphs.indices.contains(n - 1) ? n : nil }
        guard !at.quote.isEmpty else { return nil }
        let texts = page.paragraphs.map(\.text)
        // Exactly, and else with U+FFFD in what was saved standing for one letter (ReplacementMatch).
        let tolerant = [at.quote, at.contextBefore, at.contextAfter].contains(where: ReplacementMatch.holds)
        for loose in tolerant ? [false, true] : [false] {
            let same = texts.indices.filter { i in
                let words = String(texts[i].prefix(writingQuote))
                return loose ? ReplacementMatch.equal(at.quote, words) : words == at.quote
            }
            if same.count == 1 { return same[0] + 1 }
            let agreeing = same.filter { i in
                let before = i > 0 ? texts[i - 1] : "", after = i + 1 < texts.count ? texts[i + 1] : ""
                let agreesBefore = at.contextBefore.count < 32
                    ? (loose ? ReplacementMatch.equal(at.contextBefore, before) : before == at.contextBefore)
                    : (loose ? ReplacementMatch.hasSuffix(before, at.contextBefore) : before.hasSuffix(at.contextBefore))
                let agreesAfter = at.contextAfter.count < 32
                    ? (loose ? ReplacementMatch.equal(at.contextAfter, after) : after == at.contextAfter)
                    : (loose ? ReplacementMatch.hasPrefix(after, at.contextAfter) : after.hasPrefix(at.contextAfter))
                return agreesBefore && agreesAfter
            }
            if agreeing.count == 1 { return agreeing[0] + 1 }
            if !same.isEmpty { return nil }
        }
        return nil
    }

    // MARK: Names of places in books

    /// How an anchor on a book reads ("Institutes · Chapter 8: Credibility of Scripture ¶3"), for
    /// note cards, messages and the history; Anchor.reference asks here for anything not Scripture.
    nonisolated static func describe(_ a: Anchor) -> String {
        guard let page = PageID(anchor: a) else { return "\(a.book) \(a.chapter):\(a.start)" }
        let names = Names.shared.names(of: page)
        if page.book.kind == .otherBook, !page.key.hasSuffix(".prologue"), !names.page.isEmpty {
            // A book outside the 66 at its verses, as the Bible's: "Tobit 3:5 · Douay", "Susanna 5 · KJV".
            let verses = a.start == a.end ? "\(a.start)" : "\(a.start)–\(a.end)"
            let text = names.book.components(separatedBy: " · ").count > 1 ? names.book.components(separatedBy: " · ").last ?? "" : ""
            let place = names.page.last?.isNumber == true ? "\(names.page):\(verses)" : "\(names.page) \(verses)"
            return place + (text.isEmpty ? "" : " · " + text)
        }
        let paragraph = a.start == a.end ? " ¶\(a.start)" : " ¶\(a.start)–\(a.end)"
        return short(names.book, 30) + (names.page.isEmpty ? "" : " · " + short(names.page, 34)) + paragraph
    }

    /// A title cut to its first part ("Institutes of the Christian Religion" stays; "Chapter 5. - The
    /// Knowledge of God…" is "Chapter 5"; "1. The Happiness of God: Foundation…" is "1. The Happiness of God").
    nonisolated static func short(_ title: String, _ most: Int) -> String {
        var t = title
        for mark in [" - ", " — ", ": ", " – "] {
            if let r = t.range(of: mark), t.distance(from: t.startIndex, to: r.lowerBound) >= 4 { t = String(t[..<r.lowerBound]) }
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,;"))
        return t.count > most ? String(t.prefix(most - 1)).trimmingCharacters(in: .whitespaces) + "…" : t
    }

    /// Book and page names for `describe`, read once from the shelf the app registers.
    final class Names: @unchecked Sendable {
        static let shared = Names()
        private let lock = NSLock()
        private var books: [String: String] = [:]
        private var pages: [String: String] = [:]
        /// Set by the app once its reference data is open.
        var shelf: ReadingShelf?

        func names(of page: PageID) -> (book: String, page: String) {
            lock.lock()
            defer { lock.unlock() }
            let book = books[page.book.resource] ?? {
                let found = shelf?.info(page.book).map { $0.kind == .commentary ? $0.short : $0.title } ?? page.book.id
                books[page.book.resource] = found
                return found
            }()
            let title = pages[page.id] ?? {
                let found = shelf?.pageTitle(page) ?? ""
                pages[page.id] = found
                return found
            }()
            return (book, title)
        }

        func forget() {
            lock.lock()
            books = [:]
            pages = [:]
            lock.unlock()
        }
    }

    // MARK: Inline Markdown (the vault's books)

    /// A Markdown paragraph as plain words and where its italics, bold and Scripture are:
    /// `*italic*`, `**bold**`, `==marked==`, `[words](url)`, `[[wikilinks|alias]]` (a link to a
    /// chapter of the Bible is a reference), then references written in the prose ("Rom. 8:28").
    static func inline(_ markdown: String, books: [(name: String, chapters: Int)]) -> Paragraph {
        var out = ""
        var italics: [NSRange] = [], bold: [NSRange] = [], refs: [Link] = []
        var italicFrom: Int?, boldFrom: Int?
        let chars = Array(markdown)
        var i = 0
        func length() -> Int { out.utf16Length }
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count, "*_[]()#`=\\".contains(chars[i + 1]) {
                out.append(chars[i + 1]); i += 2; continue
            }
            if c == "[", i + 1 < chars.count, chars[i + 1] == "[" {
                // [[target#fragment|alias]]
                if let close = (i + 2..<chars.count).first(where: { chars[$0] == "]" && $0 + 1 < chars.count && chars[$0 + 1] == "]" }) {
                    let raw = String(chars[i...close + 1])
                    if let link = VaultText.links(in: raw).first {
                        let start = length()
                        out += link.label
                        if let p = VaultText.passage(link, books: books) {
                            refs.append(Link(range: NSRange(location: start, length: length() - start), passage: p))
                        }
                    }
                    i = close + 2
                    continue
                }
            }
            if c == "[", let close = (i + 1..<chars.count).first(where: { chars[$0] == "]" }), close + 1 < chars.count, chars[close + 1] == "(",
               let end = (close + 2..<chars.count).first(where: { chars[$0] == ")" }) {
                out += String(chars[(i + 1)..<close])
                i = end + 1
                continue
            }
            if c == "=", i + 1 < chars.count, chars[i + 1] == "=" { i += 2; continue }
            if c == "`" { i += 1; continue }
            if (c == "*" || c == "_"), i + 1 < chars.count, chars[i + 1] == c {
                if let from = boldFrom { bold.append(NSRange(location: from, length: length() - from)); boldFrom = nil } else { boldFrom = length() }
                i += 2
                continue
            }
            if c == "*" || (c == "_" && (i == 0 || !chars[i - 1].isLetter || italicFrom != nil) && (italicFrom != nil || (i + 1 < chars.count && !chars[i + 1].isWhitespace))) {
                if let from = italicFrom { italics.append(NSRange(location: from, length: length() - from)); italicFrom = nil } else { italicFrom = length() }
                i += 1
                continue
            }
            out.append(c)
            i += 1
        }
        // References written in the words, where no link is already.
        for link in links(in: out, books: books) where !refs.contains(where: { NSIntersectionRange($0.range, link.range).length > 0 }) {
            refs.append(link)
        }
        refs.sort { $0.range.location < $1.range.location }
        return Paragraph(kind: .text, text: out, italics: italics.filter { $0.length > 0 }, bold: bold.filter { $0.length > 0 }, refs: refs)
    }

    /// References written in plain words (a commentary's), as links.
    /// References written in prose, as links: the modern form ("Rom 8:28; 9:4", References.inText)
    /// and the old one the classics and their commentaries use, a chapter in Roman numerals or
    /// with a full stop ("Zech. xiii. 1", "Matt. V. 1, 2", "Ps. cxix. 105", "John 1. 32-34").
    static func links(in text: String, books: [(name: String, chapters: Int)]) -> [Link] {
        var at = 0, found: [Link] = []
        for piece in References.inText(text, books: books) {
            switch piece {
            case .text(let t): at += t.utf16Length
            case .passage(let label, let ref):
                found.append(Link(range: NSRange(location: at, length: label.utf16Length), passage: ref))
                at += label.utf16Length
            }
        }
        for link in oldStyle(in: text, books: books) where !found.contains(where: { NSIntersectionRange($0.range, link.range).length > 0 }) {
            found.append(link)
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    /// "Zech. xiii. 1", "1 Cor. xv. 22, 45", "Matt. V. 1, 2", "Ps. cxix. 105-112", "John 1. 32-34":
    /// a book, its chapter in Roman numerals (or Arabic) and a full stop or comma, then verses.
    /// Only a book the references know, and a chapter and verse it has, make a link.
    private static let oldForm = try! NSRegularExpression(pattern:
        #"(?<![\w])((?:[1-3]\s?|I{1,3}\s)?[A-Z][a-z]{0,12}\.?(?:\s(?:of\s)?[A-Z][a-z]+)?)\s([ivxlc]{1,8}|[IVXLC]{1,8}|\d{1,3})([.,])\s?(\d{1,3})(?:\s?[-–]\s?(\d{1,3}))?((?:,\s?\d{1,3}(?:\s?[-–]\s?\d{1,3})?(?![\d.]\s?\d))*)"#)
    private static let carriedVerse = try! NSRegularExpression(pattern: #",\s?(\d{1,3})(?:\s?[-–]\s?(\d{1,3}))?"#)

    static func roman(_ text: String) -> Int? {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100]
        let letters = Array(text.lowercased())
        guard !letters.isEmpty, letters.allSatisfy({ values[$0] != nil }) else { return nil }
        var total = 0
        for (i, c) in letters.enumerated() {
            let v = values[c]!
            if i + 1 < letters.count, v < values[letters[i + 1]]! { total -= v } else { total += v }
        }
        // Only numbers written the usual way (not "iiiii" or "vx").
        return total > 0 && total < 200 && romanString(total) == text.lowercased() ? total : nil
    }

    static func romanString(_ n: Int) -> String {
        var n = n, out = ""
        for (value, letters) in [(100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
            while n >= value { out += letters; n -= value }
        }
        return out
    }

    static func oldStyle(in text: String, books: [(name: String, chapters: Int)]) -> [Link] {
        let ns = text as NSString
        var found: [Link] = []
        for m in oldForm.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
            guard var name = group(1), let chapterText = group(2), let verse = group(4).flatMap(Int.init) else { continue }
            // An Arabic chapter needs its full stop ("John 1. 32"): "Psalm 23, 24 and 25" is three psalms.
            if Int(chapterText) != nil, group(3) == "," { continue }
            guard let chapter = Int(chapterText) ?? roman(chapterText) else { continue }
            var start = m.range(at: 1).location
            func passage(_ name: String, _ v: Int, _ end: Int?) -> PassageRef? {
                let wanted = "\(name.hasSuffix(".") ? String(name.dropLast()) : name) \(chapter):\(v)" + (end.map { "-\($0)" } ?? "")
                if case .passage(let ref)? = References.parse(wanted, books: books) { return ref }
                return nil
            }
            var first = passage(name, verse, group(5).flatMap(Int.init))
            if first == nil, let space = name.firstIndex(of: " ") {
                // "See Rom. viii. 28": the word before the book isn't part of it.
                let word = String(name[...space])
                if !(word.count <= 3 && word.first.map { "123I".contains($0) } == true) {
                    name = String(name.dropFirst(word.count))
                    start += (word as NSString).length
                    first = passage(name, verse, group(5).flatMap(Int.init))
                }
            }
            guard let head = first else { continue }
            // The first passage reaches to the end of its own verses; carried verses after it are links of their own.
            let tail = m.range(at: 6)
            let headEnd = tail.location == NSNotFound ? NSMaxRange(m.range) : tail.location
            found.append(Link(range: NSRange(location: start, length: headEnd - start), passage: head))
            guard tail.location != NSNotFound, tail.length > 0 else { continue }
            let rest = ns.substring(with: tail) as NSString
            for piece in carriedVerse.matches(in: rest as String, range: NSRange(location: 0, length: rest.length)) {
                guard let v = Int(rest.substring(with: piece.range(at: 1))) else { continue }
                let end = piece.range(at: 2).location == NSNotFound ? nil : Int(rest.substring(with: piece.range(at: 2)))
                guard let ref = passage(name, v, end) else { continue }
                // The verse's own digits (and its range), not the comma before it.
                let digits = piece.range(at: 1)
                let to = piece.range(at: 2).location == NSNotFound ? NSMaxRange(digits) : NSMaxRange(piece.range(at: 2))
                found.append(Link(range: NSRange(location: tail.location + digits.location, length: to - digits.location), passage: ref))
            }
        }
        return found
    }
}

extension Reading.BookInfo {
    var kind: Reading.Kind { id.kind }
    /// A commentary's short name (as the menus have it), else the title.
    var short: String { group.isEmpty || kind != .commentary ? title : (title.count > 28 ? String(title.prefix(26)) + "…" : title) }
}

/// Every book there is to read, from the reference files: classic books, your vault's books and
/// the commentaries. Read only.
final class ReadingShelf {
    let classic: Books
    let vault: VaultData
    let library: OpenLibrary
    let sermons: Sermons?
    /// The Bible's books and chapters (for reading references, and a commentary's pages in order).
    var bible: [(name: String, chapters: Int)] = []
    /// A chapter's last verse in your NASB95 (for "Verses 4–the end").
    var lastVerse: (String, Int) -> Int? = { _, _ in nil }

    init(classic: Books, vault: VaultData, library: OpenLibrary, sermons: Sermons? = nil) {
        self.classic = classic
        self.vault = vault
        self.library = library
        self.sermons = sermons
    }

    static let spurgeon = Reading.BookID(kind: .sermons, id: "spurgeon")

    /// The passage a title names when it is one ("Exodus 1:1-14", "Psalm 23"): most of the title.
    func titlePassage(_ title: String) -> PassageRef? {
        let bare = title.replacingOccurrences(of: #"^\s*(?:Message|Sermon|Chapter)\s+\d+[:.]?\s*"#, with: "", options: .regularExpression)
        if case .passage(let ref)? = References.parse(bare.replacingOccurrences(of: "–", with: "-"), books: bible) { return ref }
        let links = Reading.links(in: bare, books: bible)
        guard let first = links.first, Double(first.range.length) >= Double((bare as NSString).length) * 0.5 else { return nil }
        return first.passage
    }

    private var followsCache: [Reading.BookID: Bool] = [:]
    private var commentaryPages: [String: [(book: String, chapter: Int)]] = [:]
    private var infoCache: [Reading.BookID: Reading.BookInfo] = [:]
    private var loadedInfoKinds: Set<Reading.Kind> = []
    private var pageCache: [Reading.PageID: Reading.Page] = [:]
    private var pageCacheOrder: [Reading.PageID] = []
    private static let maxCachedPages = 6

    // MARK: Books

    func books(_ kind: Reading.Kind) -> [Reading.BookInfo] {
        switch kind {
        case .classic:
            return classic.books().map {
                Reading.BookInfo(id: .init(kind: .classic, id: $0.id), title: $0.title, author: $0.author, group: $0.group, pages: $0.sections, words: $0.words)
            }
        case .vault:
            // Your books, then the sermon collections (Example Chapel, Desiring God, Gospel in Life).
            return vault.collections().map(Self.vaultInfo)
        case .sermons:
            guard let sermons else { return [] }
            var found: [Reading.BookInfo] = []
            if sermons.isAvailable {
                found.append(Reading.BookInfo(id: Self.spurgeon, title: SermonItems.spurgeon, author: "C. H. Spurgeon", group: "Sermons",
                                              pages: sermons.count, words: 0))
            }
            // SermonIndex's, a source with no contents: its sermons open one by one (lane content-sermonindex).
            if sermons.index.isAvailable {
                found.append(Reading.BookInfo(id: SermonIndex.book, title: SermonIndex.name, author: "", group: "Sermons",
                                              pages: sermons.index.count, words: 0))
            }
            return found
        case .commentary:
            let groups = library.commentaryGroups
            return library.sources(kind: "commentary").map {
                Reading.BookInfo(id: .init(kind: .commentary, id: $0.id), title: $0.name, author: $0.short,
                                 group: groups[$0.id]?.name ?? "Commentaries", pages: $0.rows, words: 0)
            }
        case .otherBook:
            // Each book in each text that has it, its own book (Tobit in the Douay, Tobit in the KJV).
            return library.otherBooks().flatMap { book in
                book.texts.map { text in
                    Reading.BookInfo(id: .other(text: text.id, book: book.id), title: Self.otherTitle(book, text), author: text.name,
                                     group: Reading.Kind.otherBook.name, pages: book.chapters, words: 0)
                }
            }
        }
    }

    private static func vaultInfo(_ c: VaultData.Collection) -> Reading.BookInfo {
        let (title, author) = splitAuthor(c.name, fallback: c.author)
        return Reading.BookInfo(id: .init(kind: .vault, id: c.name), title: title, author: author,
                                group: c.kind == "sermon" ? "Sermons in your vault" : "Your books", pages: c.documents, words: c.words)
    }

    /// "Tobit · Douay": the book and the text, so two texts side by side tell their tabs apart.
    static func otherTitle(_ book: OpenLibrary.OtherBook, _ text: OpenLibrary.Source) -> String {
        book.shortName + " · " + text.short
    }

    func info(_ id: Reading.BookID) -> Reading.BookInfo? {
        // Vault and otherBook SQLite files can grow or change while the app is open; never freeze misses for them.
        // (The vault's count is kept in VaultData, and made again when its file changes.)
        if id.kind == .vault { return vault.collections().first { $0.name == id.id }.map(Self.vaultInfo) }
        if id.kind == .otherBook { return books(id.kind).first { $0.id == id } }
        if let found = infoCache[id] { return found }
        if loadedInfoKinds.contains(id.kind) { return nil }
        let all = books(id.kind)
        for item in all { infoCache[item.id] = item }
        loadedInfoKinds.insert(id.kind)
        return infoCache[id]
    }

    /// "Desiring God (Piper)" → ("Desiring God", "Piper").
    static func splitAuthor(_ collection: String, fallback: String) -> (String, String) {
        if collection.hasSuffix(")"), let open = collection.range(of: " (", options: .backwards) {
            return (String(collection[..<open.lowerBound]), String(collection[open.upperBound...].dropLast()))
        }
        return (collection, fallback)
    }

    /// Where a book begins: its first page with words.
    func firstPage(_ id: Reading.BookID) -> Reading.PageID? {
        switch id.kind {
        case .classic:
            return classic.firstReadable(book: id.id).map { Reading.PageID(book: id, key: id.id, number: $0 + 1) }
        case .vault:
            var path: String?
            vault.query("SELECT path FROM documents WHERE kind IN ('book','sermon') AND collection=? ORDER BY ord LIMIT 1", [id.id]) { path = $0.text(0) }
            return path.map { Reading.PageID(book: id, key: $0, number: 1) }
        case .commentary:
            // Its first chapter in the Bible's order, a book at a time through the index.
            for name in bible.map(\.name) {
                var first: Int?
                library.query("SELECT MIN(chapter) FROM comments WHERE book=? AND source=?", [name, id.id]) { first = $0.optionalInt(0) }
                if let first { return Reading.PageID(book: id, key: name, number: first) }
            }
            return bible.isEmpty ? chapters(of: id.id).first.map { Reading.PageID(book: id, key: $0.book, number: $0.chapter) } : nil
        case .sermons:
            if id == SermonIndex.book {
                return sermons?.index.allCards().first.map { Reading.PageID(book: id, key: id.id, number: $0.id) }
            }
            return sermons?.isAvailable == true ? Reading.PageID(book: id, key: id.id, number: 1) : nil
        case .otherBook:
            guard let (text, book) = id.otherParts else { return nil }
            let have = library.otherChapters(text: text, book: book)
            if have.prologue { return Reading.PageID(book: id, key: Reading.prologueKey(book), number: 1) }
            return have.chapters.first.map { Reading.PageID(book: id, key: book, number: $0) }
        }
    }

    /// A page's title without reading the page.
    func pageTitle(_ page: Reading.PageID) -> String? {
        switch page.book.kind {
        case .classic: return classic.sectionTitle(book: page.key, ord: page.number - 1)
        case .vault:
            var title: String?
            vault.query("SELECT title FROM documents WHERE path=?", [page.key]) { title = $0.text(0) }
            return title
        case .commentary: return (page.key == "Psalms" ? "Psalm" : page.key) + " \(page.number)"
        case .sermons:
            // Each file answers only for its own ids: never sermons:spurgeon#<one of SermonIndex's>.
            guard page.book == Sermons.book(of: page.number) else { return nil }
            return page.book == SermonIndex.book ? sermons?.index.heading(page.number) : sermons?.heading(page.number)
        case .otherBook:
            guard let (_, book) = page.book.otherParts, let other = library.otherBook(book) else { return nil }
            return page.key == Reading.prologueKey(book) ? "Prologue" : other.title(page.number)
        }
    }

    // MARK: Pages

    #if DEBUG
    /// How many pages were built (the tests: a section's page is built once, not once per block).
    private(set) var pageBuilds = 0
    #endif

    func page(_ id: Reading.PageID) -> Reading.Page? {
        if id.book.kind != .vault && id.book.kind != .otherBook, let cached = pageCache[id] {
            return cached
        }
        #if DEBUG
        pageBuilds += 1
        #endif
        let built: Reading.Page?
        switch id.book.kind {
        case .classic: built = classicPage(id)
        case .vault: built = vaultPage(id)
        case .commentary: built = commentaryPage(id)
        case .sermons: built = sermonPage(id)
        case .otherBook: built = otherPage(id)
        }
        if id.book.kind != .vault && id.book.kind != .otherBook, let built {
            pageCache[id] = built
            pageCacheOrder.removeAll { $0 == id }
            pageCacheOrder.append(id)
            if pageCacheOrder.count > Self.maxCachedPages {
                let drop = pageCacheOrder.removeFirst()
                pageCache.removeValue(forKey: drop)
            }
        }
        return built
    }

    /// A classic's or a sermon's blocks (Sermons.Block) as paragraphs: italics and marked
    /// references kept, written references found ("see Rom. 8:28"), blank blocks left out.
    func paragraphs(_ blocks: [(offset: Int, block: Sermons.Block)]) -> [Reading.Paragraph] {
        var paragraphs: [Reading.Paragraph] = []
        for (offset, block) in blocks {
            var text = "", italics: [NSRange] = [], refs: [Reading.Link] = [], webs: [Reading.WebLink] = []
            for span in block.spans {
                let start = text.utf16Length
                switch span {
                case .text(let t):
                    text += t
                    for link in Reading.links(in: t, books: bible) {
                        refs.append(Reading.Link(range: NSRange(location: start + link.range.location, length: link.range.length), passage: link.passage))
                    }
                case .italic(let t):
                    text += t
                    italics.append(NSRange(location: start, length: t.utf16Length))
                case .ref(let label, let ref):
                    text += label
                    if let ref { refs.append(Reading.Link(range: NSRange(location: start, length: label.utf16Length), passage: ref.opening)) }
                case .web(let label, let url):
                    text += label
                    webs.append(Reading.WebLink(range: NSRange(location: start, length: label.utf16Length), url: url))
                }
            }
            let kind: Reading.Paragraph.Kind = switch block.kind {
            case "h": .heading(2)
            case "q": .quote
            case "n": .note
            default: .text
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            refs.sort { $0.range.location < $1.range.location }
            paragraphs.append(Self.capitalsAsHeading(Reading.Paragraph(kind: kind, text: text, italics: italics, refs: refs, block: offset, webs: webs)))
        }
        return paragraphs
    }

    /// One of Spurgeon's sermons: the occasion, his text, then the sermon; the volume above it.
    private func sermonPage(_ id: Reading.PageID) -> Reading.Page? {
        // Each file answers only for its own ids, so a page is never keyed under the other source.
        guard id.book == Sermons.book(of: id.number) else { return nil }
        if id.book == SermonIndex.book { return indexedSermonPage(id) }
        guard let sermons, let sermon = sermons.sermon(id.number) else { return nil }
        var paragraphs: [Reading.Paragraph] = []
        if !sermon.occasion.isEmpty { paragraphs.append(Reading.Paragraph(kind: .note, text: sermon.occasion)) }
        if !sermon.quote.isEmpty {
            paragraphs.append(Reading.Paragraph(kind: .quote, text: sermon.quote, refs: Reading.links(in: sermon.quote, books: bible)))
        }
        paragraphs += self.paragraphs(sermon.blocks.enumerated().map { ($0.offset, $0.element) })
        let card = sermon.card
        return Reading.Page(id: id, bookTitle: SermonItems.spurgeon, author: "C. H. Spurgeon",
                            title: [card.label, card.title].filter { !$0.isEmpty }.joined(separator: " · "),
                            path: ["Volume \(card.volume)"] + (card.year.map { [$0] } ?? []), paragraphs: paragraphs,
                            previous: sermon.previous.map { Reading.PageID(book: id.book, key: id.key, number: $0.id) },
                            next: sermon.next.map { Reading.PageID(book: id.book, key: id.key, number: $0.id) },
                            credit: Sermons.attribution + ".", sha256: Reading.hash(paragraphs),
                            on: sermon.texts.first?.opening)
    }

    /// One of SermonIndex's sermons (lane content-sermonindex): a transcript's note, then the words,
    /// the preacher and "SermonIndex" in its head, the licence and its page there in the credit. A
    /// sermon by itself: no volume, no neighbours.
    private func indexedSermonPage(_ id: Reading.PageID) -> Reading.Page? {
        guard let sermon = sermons?.index.sermon(id.number) else { return nil }
        var paragraphs: [Reading.Paragraph] = []
        if !sermon.occasion.isEmpty { paragraphs.append(Reading.Paragraph(kind: .note, text: sermon.occasion)) }
        paragraphs += self.paragraphs(sermon.blocks.enumerated().map { ($0.offset, $0.element) })
        let card = sermon.card
        let credit = "\(card.preacher), from \(SermonIndex.name)" + (card.url.map { $0.isEmpty ? "" : " (\($0))" } ?? "")
            + ": \(SermonIndex.licence)."
        return Reading.Page(id: id, bookTitle: SermonIndex.name, author: card.preacher, title: card.title,
                            path: [card.preacher], paragraphs: paragraphs, previous: nil, next: nil,
                            credit: credit, sha256: Reading.hash(paragraphs), on: sermon.texts.first?.opening)
    }

    private func classicPage(_ id: Reading.PageID) -> Reading.Page? {
        guard let sectionID = classic.sectionID(book: id.key, ord: id.number - 1), let section = classic.section(sectionID),
              // A rebuild between the two reads can give another book's or another place's section:
              // nothing is shown rather than another page's words under this page's id (lane own-books).
              section.row.book == id.key, section.row.order == id.number - 1 else { return nil }
        let paragraphs = self.paragraphs(Books.shown(section.blocks, title: section.row.title))
        let book = section.book
        let parts = section.row.children > 0 && paragraphs.isEmpty ? contents(id.book, under: String(section.row.id)) : []
        return Reading.Page(id: id, bookTitle: book.title, author: book.author, title: section.row.title,
                            path: section.path.map(\.title).filter { $0 != book.title }, paragraphs: paragraphs,
                            previous: section.previous.map { Reading.PageID(book: id.book, key: id.key, number: $0.order + 1) },
                            next: section.next.map { Reading.PageID(book: id.book, key: id.key, number: $0.order + 1) },
                            credit: "\(book.title), \(book.author) (\(book.written)): \(book.licence).",
                            sha256: Reading.hash(paragraphs), parts: parts, on: titlePassage(section.row.title))
    }

    private func vaultPage(_ id: Reading.PageID) -> Reading.Page? {
        guard let docID = vault.documentID(path: id.key), let doc = vault.document(docID) else { return nil }
        var paragraphs: [Reading.Paragraph] = []
        for (i, block) in VaultText.blocks(doc.body).enumerated() {
            // Each paragraph knows the block it came from, so a clipping (kept by block) opens at its
            // place in the book's tab (lane BOOK, W1-65); the page's hash is its text alone.
            let made = paragraphs.count
            defer { for j in made..<paragraphs.count { paragraphs[j].block = i } }
            switch block {
            case .heading(let level, let text):
                // The chapter's own title again at its top isn't repeated.
                if i == 0, Self.same(text, doc.card.title) { continue }
                var p = Reading.inline(text, books: bible)
                p.kind = .heading(level)
                paragraphs.append(p)
            case .paragraph(let text, _):
                let p = Reading.inline(text, books: bible)
                if !p.text.trimmingCharacters(in: .whitespaces).isEmpty { paragraphs.append(p) }
            case .list(_, let items):
                for item in items {
                    var p = Reading.inline(item.text, books: bible)
                    p.kind = .item(item.depth)
                    paragraphs.append(p)
                }
            case .quote(_, let title, let body):
                if let title, !title.isEmpty {
                    var p = Reading.inline(title, books: bible)
                    p.kind = .heading(4)
                    paragraphs.append(p)
                }
                for line in body.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    var p = Reading.inline(line, books: bible)
                    p.kind = .quote
                    paragraphs.append(p)
                }
            case .table(let rows):
                for row in rows {
                    paragraphs.append(Reading.inline(row.joined(separator: " · "), books: bible))
                }
            case .embed(let line):
                // The converted books' figures (`![](images/p001.jpeg)`), from vault.sqlite3.
                if let target = VaultText.markdownImage(line) {
                    paragraphs.append(Reading.Paragraph(kind: .picture(VaultText.markdownImagePath(target, note: id.key)), text: ""))
                }
            case .rule:
                continue
            }
        }
        paragraphs = Self.tidy(paragraphs)
        var previous: String?, next: String?, ord = 0
        vault.query("SELECT ord FROM documents WHERE id=?", [docID]) { ord = $0.int(0) }
        vault.query("SELECT path FROM documents WHERE kind IN ('book','sermon') AND collection=? AND ord<? ORDER BY ord DESC LIMIT 1",
                    [doc.card.collection, ord]) { previous = $0.text(0) }
        vault.query("SELECT path FROM documents WHERE kind IN ('book','sermon') AND collection=? AND ord>? ORDER BY ord LIMIT 1",
                    [doc.card.collection, ord]) { next = $0.text(0) }
        let (title, author) = Self.splitAuthor(doc.card.collection, fallback: doc.card.author ?? "")
        return Reading.Page(id: id, bookTitle: title, author: author, title: doc.card.title, path: [], paragraphs: paragraphs,
                            previous: previous.map { Reading.PageID(book: id.book, key: $0, number: 1) },
                            next: next.map { Reading.PageID(book: id.book, key: $0, number: 1) },
                            credit: "\(doc.card.collection), from your Obsidian vault (read only; edit it in Obsidian).",
                            sha256: Reading.hash(paragraphs), on: titlePassage(doc.card.title))
    }

    /// A chapter of a book outside the 66 in one text (lane notes-outside-the-66): a paragraph a
    /// verse, so paragraph n is verse n at the KJV Apocrypha's numbering (anchors' `start` and
    /// `end`), a verse this text lacks an empty paragraph, the text's own number and any heading
    /// drawn before the words. Sirach's prologue is a page of its own (`Reading.prologueKey`).
    /// Its fingerprint is over the (number, words) pairs, so a rebuild that moves words to other
    /// numbers makes notes find their words again by quote, or wait (`Reading.locate`).
    private func otherPage(_ id: Reading.PageID) -> Reading.Page? {
        guard let (text, book) = id.book.otherParts, let other = library.otherBook(book),
              let source = other.texts.first(where: { $0.id == text }) else { return nil }
        let isPrologue = id.key == Reading.prologueKey(book)
        guard isPrologue ? id.number == 1 : (id.key == book && id.number >= 1) else { return nil }
        let rows = library.otherRows(text: text, book: book, chapter: isPrologue ? 1 : id.number)
        var paragraphs: [Reading.Paragraph] = [], pairs: [String] = []
        if isPrologue {
            guard let prologue = rows.first(where: { $0.verse == 0 }) else { return nil }
            if let heading = prologue.heading?.trimmingCharacters(in: .whitespacesAndNewlines), !heading.isEmpty {
                paragraphs.append(Reading.Paragraph(kind: .heading(2), text: heading))
            }
            for line in prologue.text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                paragraphs.append(Reading.Paragraph(kind: .text, text: line))
            }
            pairs = paragraphs.enumerated().map { "\($0.offset + 1)\t" + $0.element.text }
        } else {
            let verses = Dictionary(rows.filter { $0.verse >= 1 }.map { ($0.verse, $0) }, uniquingKeysWith: { a, _ in a })
            guard let last = verses.keys.max() else { return nil }
            // Words before verse 1 on a later chapter (Sirach 51's "A Prayer of …") head verse 1.
            let superscription = id.number == 1 ? nil : rows.first { $0.verse == 0 }?.text
            for n in 1...last {
                let row = verses[n]
                let heading = [n == 1 ? superscription : nil, row?.heading]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    .joined(separator: "\n")
                paragraphs.append(Reading.Paragraph(kind: .verse(n, own: row?.native.map { Self.ownNumber($0, book: other, chapter: id.number) },
                                                                 heading: heading.isEmpty ? nil : heading),
                                                    text: row?.text ?? ""))
                pairs.append("\(n)\t" + (row?.text ?? ""))
            }
        }
        let have = library.otherChapters(text: text, book: book)
        let pages = (have.prologue ? [Reading.PageID(book: id.book, key: Reading.prologueKey(book), number: 1)] : [])
            + have.chapters.map { Reading.PageID(book: id.book, key: book, number: $0) }
        let here = pages.firstIndex(of: id)
        let digest = SHA256.hash(data: Data(pairs.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        return Reading.Page(id: id, bookTitle: Self.otherTitle(other, source), author: source.name,
                            title: isPrologue ? "Prologue" : other.title(id.number), path: [other.name], paragraphs: paragraphs,
                            previous: here.flatMap { $0 > 0 ? pages[$0 - 1] : nil },
                            next: here.flatMap { $0 + 1 < pages.count ? pages[$0 + 1] : nil },
                            credit: other.status + "\n\n" + OpenLibrary.credit(source), sha256: digest)
    }

    /// A text's own number for a verse, short where it can be: "43–45" for "1 Maccabees 1:43–45"
    /// on 1 Maccabees 1, "2:1" for another chapter of the book, the whole of it for another book
    /// ("Daniel 13:1" for the Douay's Susanna).
    static func ownNumber(_ native: String, book: OpenLibrary.OtherBook, chapter: Int) -> String {
        guard let space = native.lastIndex(of: " ") else { return native }
        let name = String(native[..<space]), place = String(native[native.index(after: space)...])
        guard name == book.shortName || name.hasPrefix(book.shortName + " ") || name == book.name else { return native }
        if let colon = place.firstIndex(of: ":"), Int(place[..<colon]) == chapter { return String(place[place.index(after: colon)...]) }
        return place
    }

    private func commentaryPage(_ id: Reading.PageID) -> Reading.Page? {
        let book = id.key, chapter = id.number
        guard let c = library.chapterCommentary(book: book, chapter: chapter, source: id.book.id) else { return nil }
        let last = lastVerse(book, chapter) ?? 999
        var paragraphs: [Reading.Paragraph] = []
        let whole = PassageRef(book: book, chapter: chapter)
        if let overview = c.overview {
            for line in overview.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                paragraphs.append(Reading.Paragraph(kind: .text, text: line, refs: Reading.links(in: line, books: bible), on: whole))
            }
        }
        for e in c.entries {
            let wholeChapter = e.whole || (e.verse <= 1 && e.last >= max(last, 999))
            let on = wholeChapter ? whole
                : PassageRef(book: book, chapter: chapter, verse: max(1, e.verse), endVerse: min(e.last, last) > e.verse ? min(e.last, last) : nil)
            paragraphs.append(Reading.Paragraph(kind: .label, text: OpenLibrary.span(e, lastVerse: last), on: on))
            for line in e.text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                paragraphs.append(Reading.Paragraph(kind: .text, text: line, refs: Reading.links(in: line, books: bible), on: on))
            }
        }
        func at(_ p: (book: String, chapter: Int)?) -> Reading.PageID? {
            p.map { Reading.PageID(book: id.book, key: $0.book, number: $0.chapter) }
        }
        return Reading.Page(id: id, bookTitle: c.source.name, author: c.source.short,
                            title: (book == "Psalms" ? "Psalm" : book) + " \(chapter)", path: [book], paragraphs: paragraphs,
                            previous: at(commentaryNeighbour(id.book.id, book: book, chapter: chapter, -1)),
                            next: at(commentaryNeighbour(id.book.id, book: book, chapter: chapter, 1)),
                            credit: OpenLibrary.credit(c.source), sha256: Reading.hash(paragraphs))
    }

    /// Whether a commentary has something on a chapter: one look through the index on book and
    /// chapter. Listing all its chapters (`chapters(of:)`) reads every comment in the library, which
    /// took Matthew Henry 233 ms the first time each launch (0.88.0's profile).
    func commentaryHas(_ source: String, book: String, chapter: Int) -> Bool {
        if let pages = commentaryPages[source] { return pages.contains { $0.book == book && $0.chapter == chapter } }
        var found = false
        library.query("SELECT 1 FROM comments WHERE book=? AND chapter=? AND source=? LIMIT 1", [book, chapter, source]) { _ in found = true }
        return found
    }

    /// The chapter a commentary has something on before (`step` -1) or after (1) one, in the
    /// Bible's order, through the index on book (a few books' rows, not the whole library's).
    func commentaryNeighbour(_ source: String, book: String, chapter: Int, _ step: Int) -> (book: String, chapter: Int)? {
        let names = bible.map(\.name)
        guard let start = names.firstIndex(of: book) else {
            let pages = chapters(of: source)
            guard let here = pages.firstIndex(where: { $0.book == book && $0.chapter == chapter }), pages.indices.contains(here + step) else { return nil }
            return pages[here + step]
        }
        if let pages = commentaryPages[source] {
            guard let here = pages.firstIndex(where: { $0.book == book && $0.chapter == chapter }) else { return nil }
            return pages.indices.contains(here + step) ? pages[here + step] : nil
        }
        let pick = step > 0 ? "MIN" : "MAX"
        var found: Int?
        library.query("SELECT \(pick)(chapter) FROM comments WHERE book=? AND source=? AND chapter\(step > 0 ? ">" : "<")?",
                      [book, source, chapter]) { found = $0.optionalInt(0) }
        if let found { return (book, found) }
        var i = start + step
        while names.indices.contains(i) {
            library.query("SELECT \(pick)(chapter) FROM comments WHERE book=? AND source=?", [names[i], source]) { found = $0.optionalInt(0) }
            if let found { return (names[i], found) }
            i += step
        }
        return nil
    }

    /// The chapters a commentary has something on, in the Bible's order (its Contents; a whole
    /// pass over the comments, kept once made).
    func chapters(of source: String) -> [(book: String, chapter: Int)] {
        if let found = commentaryPages[source] { return found }
        var found: [(book: String, chapter: Int)] = []
        library.query("SELECT DISTINCT book, chapter FROM comments WHERE source=?", [source]) { found.append(($0.text(0), $0.int(1))) }
        let order = Dictionary(bible.enumerated().map { ($0.element.name, $0.offset) }, uniquingKeysWith: { a, _ in a })
        found.sort { (order[$0.book] ?? 99, $0.chapter) < (order[$1.book] ?? 99, $1.chapter) }
        if !bible.isEmpty { commentaryPages[source] = found }
        return found
    }

    /// What a book's conversion from print left in your vault, put right for reading (the words
    /// anchored to are these): a chapter's first letter set apart as a drop capital ("T", then
    /// "he ultimate ground…") joined again; letters spaced out ("C h a p t e r") closed up;
    /// small capitals split from their first letter ("G OD ’ S S OVEREIGNTY") closed up; a short
    /// line in capitals set as a heading.
    static func tidy(_ paragraphs: [Reading.Paragraph]) -> [Reading.Paragraph] {
        var out: [Reading.Paragraph] = []
        var i = 0
        while i < paragraphs.count {
            var p = paragraphs[i]
            let bare = p.text.trimmingCharacters(in: .whitespaces)
            if bare.count == 1, bare.first?.isUppercase == true, i + 1 < paragraphs.count,
               paragraphs[i + 1].text.first?.isLowercase == true, case .text = paragraphs[i + 1].kind {
                var next = paragraphs[i + 1]
                let shift = bare.utf16Length
                func moved(_ r: NSRange) -> NSRange { NSRange(location: r.location + shift, length: r.length) }
                next.text = bare + next.text
                next.italics = next.italics.map(moved)
                next.bold = next.bold.map(moved)
                next.refs = next.refs.map { Reading.Link(range: moved($0.range), passage: $0.passage) }
                out.append(next)
                i += 2
                continue
            }
            if bare.wholeMatch(of: #/(?:\p{L} ){2,}\p{L}/#) != nil, p.refs.isEmpty {
                p.text = bare.replacingOccurrences(of: " ", with: "")
                p.italics = []
                p.bold = []
                p.kind = .heading(3)
            } else if p.refs.isEmpty, p.italics.isEmpty, p.bold.isEmpty, !p.text.contains(where: \.isLowercase),
                      p.text.matches(of: #/\b\p{Lu} (?=\p{Lu}{2,})/#).count >= 2 {
                p.text = p.text.replacing(#/\b(\p{Lu}) (?=\p{Lu}{2,})/#) { $0.1 }
                    .replacing(#/ ([’']) (\p{Lu})\b/#) { "\($0.1)\($0.2)" }
            }
            // A heading in split small capitals run into the paragraph after it: a heading of its own.
            if case .text = p.kind, let (heading, rest) = splitCapitals(p) {
                out.append(heading)
                out.append(rest)
            } else {
                out.append(capitalsAsHeading(p))
            }
            i += 1
        }
        return out
    }

    /// "G OD ’ S S OVEREIGNTY: T HE F OUNDATION … O URS “Our God is…”" → the heading "GOD’S
    /// SOVEREIGNTY: THE FOUNDATION … OURS" and the paragraph from "“Our God".
    static func splitCapitals(_ p: Reading.Paragraph) -> (Reading.Paragraph, Reading.Paragraph)? {
        let text = p.text
        guard let m = text.firstMatch(of: #/^[\p{Lu}’'\s:;,.\-–—]+/#) else { return nil }
        var head = String(m.0)
        let after = text[m.0.endIndex...]
        // "… HAPPINESS The implication": the capital starting the paragraph's first word isn't the heading's.
        if after.first?.isLowercase == true, let space = head.lastIndex(of: " ") { head = String(head[..<space]) }
        guard head.matches(of: #/\b\p{Lu} (?=\p{Lu}{2,})/#).count >= 2, head.count >= 12 else { return nil }
        let cut = head.utf16Length
        let restText = String(text.utf16Slice(cut)).trimmingCharacters(in: .whitespaces)
        guard !restText.isEmpty else { return nil }
        let shift = text.utf16Length - restText.utf16Length
        func moved(_ r: NSRange) -> NSRange? { r.location >= shift ? NSRange(location: r.location - shift, length: r.length) : nil }
        let title = head.trimmingCharacters(in: .whitespaces)
            .replacing(#/\b(\p{Lu}) (?=\p{Lu}{2,})/#) { $0.1 }
            .replacing(#/ ([’']) (\p{Lu})\b/#) { "\($0.1)\($0.2)" }
        var rest = p
        rest.text = restText
        rest.italics = p.italics.compactMap(moved)
        rest.bold = p.bold.compactMap(moved)
        rest.refs = p.refs.compactMap { link in moved(link.range).map { Reading.Link(range: $0, passage: link.passage) } }
        return (Reading.Paragraph(kind: .heading(3), text: title), rest)
    }

    /// A short line in capitals ("CHAPTER 5.", "THE KNOWLEDGE OF GOD CONSPICUOUS…") is a heading.
    static func capitalsAsHeading(_ p: Reading.Paragraph) -> Reading.Paragraph {
        guard case .text = p.kind, p.text.count <= 160, p.text.contains(where: \.isLetter), !p.text.contains(where: \.isLowercase) else { return p }
        var heading = p
        heading.kind = .heading(3)
        return heading
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let key = { (t: String) in t.lowercased().filter { $0.isLetter || $0.isNumber } }
        return key(a) == key(b)
    }

    // MARK: Contents

    /// A book's contents, one level at a time: `under` nil for the top.
    func contents(_ id: Reading.BookID, under: String?) -> [Reading.ContentsRow] {
        switch id.kind {
        case .classic:
            return classic.children(book: id.id, parent: under.flatMap(Int.init)).map { row in
                Reading.ContentsRow(page: Reading.PageID(book: id, key: id.id, number: row.order + 1), title: row.title,
                                    children: row.children, under: row.children > 0 ? String(row.id) : nil)
            }
        case .vault:
            var rows: [Reading.ContentsRow] = []
            vault.query("SELECT path, title FROM documents WHERE kind IN ('book','sermon') AND collection=? ORDER BY ord", [id.id]) { r in
                rows.append(Reading.ContentsRow(page: Reading.PageID(book: id, key: r.text(0), number: 1), title: r.text(1), children: 0))
            }
            return rows
        case .sermons:
            guard let sermons, id == Self.spurgeon else { return [] }
            if let under, let volume = Int(under.dropFirst()) {
                return sermons.cards(volume: volume).map {
                    Reading.ContentsRow(page: Reading.PageID(book: id, key: id.id, number: $0.id),
                                        title: [$0.label, $0.title].filter { !$0.isEmpty }.joined(separator: " · "), children: 0)
                }
            }
            return sermons.volumesWithFirst().map { v in
                Reading.ContentsRow(page: Reading.PageID(book: id, key: id.id, number: v.first),
                                    title: "Volume \(v.volume)", children: v.count, under: "v\(v.volume)")
            }
        case .commentary:
            let pages = chapters(of: id.id)
            if let book = under {
                return pages.filter { $0.book == book }.map {
                    Reading.ContentsRow(page: Reading.PageID(book: id, key: $0.book, number: $0.chapter),
                                        title: ($0.book == "Psalms" ? "Psalm" : $0.book) + " \($0.chapter)", children: 0)
                }
            }
            var books: [String] = []
            for p in pages where books.last != p.book { books.append(p.book) }
            return books.map { b in
                let count = pages.filter { $0.book == b }.count
                let first = pages.first { $0.book == b }!
                return Reading.ContentsRow(page: Reading.PageID(book: id, key: b, number: first.chapter), title: b, children: count, under: b)
            }
        case .otherBook:
            guard let (text, book) = id.otherParts, let other = library.otherBook(book) else { return [] }
            let have = library.otherChapters(text: text, book: book)
            return (have.prologue ? [Reading.ContentsRow(page: Reading.PageID(book: id, key: Reading.prologueKey(book), number: 1),
                                                         title: "Prologue", children: 0)] : [])
                + have.chapters.map { Reading.ContentsRow(page: Reading.PageID(book: id, key: book, number: $0), title: other.title($0), children: 0) }
        }
    }

    // MARK: Naming a book and a page (Claude's ops)

    /// A book by its resource ("book:institutes"), its id, or its title (whole, else the one title
    /// containing the words), among your books, the classics and the commentaries.
    func findBook(_ text: String) -> Reading.BookID? {
        if let id = Reading.BookID(resource: text), info(id) != nil { return id }
        let wanted = text.lowercased()
        let all = Reading.Kind.allCases.flatMap { books($0) }
        if let exact = all.first(where: { $0.id.id.lowercased() == wanted || $0.title.lowercased() == wanted || ($0.kind == .commentary && $0.author.lowercased() == wanted) }) {
            return exact.id
        }
        let containing = all.filter { $0.title.lowercased().contains(wanted) }
        return containing.count == 1 ? containing[0].id : nil
    }

    /// A page of a book: a classic's section by its title's words or its number in the contents
    /// (1 the first), a vault book's chapter by its title's words, a commentary's by its chapter
    /// ("John 3").
    func findPage(_ book: Reading.BookID, _ text: String) -> Reading.PageID? {
        switch book.kind {
        case .classic:
            if let n = Int(text), n >= 1, classic.sectionID(book: book.id, ord: n - 1) != nil {
                return Reading.PageID(book: book, key: book.id, number: n)
            }
            return classic.sectionPlace(book: book.id, titled: text).map { Reading.PageID(book: book, key: book.id, number: $0 + 1) }
        case .vault:
            var path: String?
            vault.query("SELECT path FROM documents WHERE collection=? AND kind IN ('book','sermon') AND title LIKE ? ORDER BY ord LIMIT 1",
                        [book.id, "%" + text + "%"]) { path = $0.text(0) }
            return path.map { Reading.PageID(book: book, key: $0, number: 1) }
        case .sermons:
            guard let sermons, book == Self.spurgeon, let found = sermons.find(number: text) ?? sermons.find(title: text) else { return nil }
            return Reading.PageID(book: book, key: book.id, number: found)
        case .commentary:
            guard case .passage(let ref)? = References.parse(text, books: bible),
                  commentaryHas(book.id, book: ref.book, chapter: ref.chapter) else { return nil }
            return Reading.PageID(book: book, key: ref.book, number: ref.chapter)
        case .otherBook:
            // "Prologue", or a chapter by its number ("3", "Tobit 3", "1 Maccabees 2").
            guard let (source, name) = book.otherParts else { return nil }
            let have = library.otherChapters(text: source, book: name)
            if text.lowercased().contains("prologue") {
                return have.prologue ? Reading.PageID(book: book, key: Reading.prologueKey(name), number: 1) : nil
            }
            let chapterText = text.components(separatedBy: ":")[0]
            guard let n = chapterText.split(whereSeparator: { !$0.isNumber }).last.flatMap({ Int($0) }), have.chapters.contains(n) else { return nil }
            return Reading.PageID(book: book, key: name, number: n)
        }
    }

    // MARK: Searching a book

    struct Found: Identifiable {
        var page: Reading.PageID
        var title: String
        var snippet: String
        /// A matched verse on books outside the 66; other readers keep finding their excerpt.
        var paragraph: Int? = nil
        var id: String { page.id + String(snippet.prefix(20)) + (paragraph.map { "#\($0)" } ?? "") }
    }

    /// The words and phrases a search looks for: "a phrase" whole, the other words one by one.
    static func terms(_ text: String) -> [String] {
        let phrases = text.matches(of: #/"([^"]+)"/#).map { String($0.1) }
        let words = text.replacing(#/"[^"]*"/#, with: " ").split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count > 1 }
        return (phrases + words).filter { !$0.isEmpty }
    }

    /// Pages of one book with these words (all of them, or "a phrase"), each with words around the
    /// first: a classic book by its index (titles first), your books and the commentaries word by word.
    func search(_ id: Reading.BookID, _ text: String, most: Int = 60) -> [Found] {
        let terms = Self.terms(text)
        guard !terms.isEmpty else { return [] }
        func like(_ column: String) -> String { terms.map { _ in "\(column) LIKE ?" }.joined(separator: " AND ") }
        let patterns: [Any?] = terms.map { "%" + $0.replacingOccurrences(of: "%", with: "") + "%" }
        switch id.kind {
        case .classic:
            return classic.search(text, book: id.id, limit: most).map {
                Found(page: Reading.PageID(book: id, key: id.id, number: $0.section.order + 1), title: $0.section.title, snippet: $0.snippet)
            }
        case .vault:
            var found: [Found] = []
            vault.query("SELECT path, title, plain FROM documents WHERE kind IN ('book','sermon') AND collection=? AND \(like("plain")) ORDER BY ord LIMIT ?",
                        [id.id] + patterns + [most]) { r in
                found.append(Found(page: Reading.PageID(book: id, key: r.text(0), number: 1), title: r.text(1), snippet: Self.around(r.text(2), terms[0])))
            }
            return found
        case .sermons:
            guard id == Self.spurgeon else { return [] }
            return (sermons?.search(text, limit: most).results ?? []).map {
                Found(page: Reading.PageID(book: id, key: id.id, number: $0.id),
                      title: [$0.label, $0.title].filter { !$0.isEmpty }.joined(separator: " · "), snippet: $0.snippet ?? "")
            }
        case .commentary:
            var byPage: [String: Found] = [:], order: [String] = []
            library.query("SELECT book, chapter, text FROM comments WHERE source=? AND \(like("text")) LIMIT 400", [id.id] + patterns) { r in
                let page = Reading.PageID(book: id, key: r.text(0), number: r.int(1))
                let text = r.text(2), whole = terms.joined(separator: " ")
                let snippet = Self.around(text, text.range(of: whole, options: .caseInsensitive) != nil ? whole : terms[0])
                if let had = byPage[page.id] {
                    // A later comment on the page with the whole words is the better one to show.
                    if had.snippet.range(of: whole, options: .caseInsensitive) == nil, snippet.range(of: whole, options: .caseInsensitive) != nil {
                        byPage[page.id]?.snippet = snippet
                    }
                    return
                }
                order.append(page.id)
                byPage[page.id] = Found(page: page, title: (page.key == "Psalms" ? "Psalm" : page.key) + " \(page.number)", snippet: snippet)
            }
            // The whole words together first ("living water" before "living" here and "water" there), then the Bible's order.
            let whole = terms.joined(separator: " ")
            let bibleOrder = Dictionary(bible.enumerated().map { ($0.element.name, $0.offset) }, uniquingKeysWith: { a, _ in a })
            let sorted = order.compactMap { byPage[$0] }.sorted {
                let a = $0.snippet.range(of: whole, options: .caseInsensitive) == nil ? 1 : 0
                let b = $1.snippet.range(of: whole, options: .caseInsensitive) == nil ? 1 : 0
                return (a, bibleOrder[$0.page.key] ?? 99, $0.page.number) < (b, bibleOrder[$1.page.key] ?? 99, $1.page.number)
            }
            return Array(sorted.prefix(most))
        case .otherBook:
            guard let (source, name) = id.otherParts else { return [] }
            var rows: [(chapter: Int, verse: Int, text: String)] = []
            library.query("SELECT chapter, verse, text FROM extra_verses WHERE source=? AND book=? AND \(like("text")) ORDER BY chapter, verse LIMIT ?",
                          [source, name] + patterns + [most]) { r in rows.append((r.int(0), r.int(1), r.text(2))) }
            return rows.map { r in
                let page = r.chapter == 1 && r.verse == 0 ? Reading.PageID(book: id, key: Reading.prologueKey(name), number: 1)
                    : Reading.PageID(book: id, key: name, number: r.chapter)
                let title = (pageTitle(page) ?? "") + (r.verse >= 1 ? ":\(r.verse)" : "")
                // A prologue's heading occupies a paragraph too; its text starts after it.
                let paragraph = r.verse >= 1 ? r.verse : self.page(page)?.paragraphs.firstIndex { p in
                    guard case .text = p.kind else { return false }
                    return terms.allSatisfy { p.text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                }.map { $0 + 1 }
                return Found(page: page, title: title, snippet: Self.around(r.text, terms[0]), paragraph: paragraph)
            }
        }
    }

    /// The words around the first place a term is, about 200 letters.
    static func around(_ text: String, _ term: String, size: Int = 200) -> String {
        guard let r = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { return String(text.prefix(size)) }
        let start = text.index(r.lowerBound, offsetBy: -min(size / 3, text.distance(from: text.startIndex, to: r.lowerBound)))
        let end = text.index(start, offsetBy: min(size, text.distance(from: start, to: text.endIndex)))
        return (start > text.startIndex ? "…" : "") + text[start..<end].replacingOccurrences(of: "\n", with: " ") + (end < text.endIndex ? "…" : "")
    }

    // MARK: Following the Bible

    /// The page of a book on a passage, and the paragraph there: a commentary's chapter; the part
    /// of a classic or vault book citing it most closely (the narrowest reference, then the earliest).
    func page(in book: Reading.BookID, for passage: PassageRef) -> (page: Reading.PageID, paragraph: Int?)? {
        let verse = passage.verse ?? 1
        let at = OpenLibrary.position(passage.chapter, verse)
        switch book.kind {
        case .commentary:
            guard commentaryHas(book.id, book: passage.book, chapter: passage.chapter) else { return nil }
            let id = Reading.PageID(book: book, key: passage.book, number: passage.chapter)
            return (id, page(id)?.paragraph(for: passage))
        case .classic:
            guard let (ord, block) = classic.closest(book: book.id, bible: passage.book, at: at) else { return nil }
            let id = Reading.PageID(book: book, key: book.id, number: ord + 1)
            let n = page(id).flatMap { p in p.paragraphs.firstIndex { ($0.block ?? -1) >= block }.map { $0 + 1 } }
            return (id, n)
        case .vault:
            var path: String?
            vault.query("""
                SELECT d.path FROM refs r JOIN documents d ON d.id=r.doc WHERE d.kind IN ('book','sermon') AND d.collection=? AND r.book=?
                AND r.start<=? AND r.finish>=? ORDER BY (r.finish-r.start), d.ord LIMIT 1
                """, [book.id, passage.book, at, at]) { path = $0.text(0) }
            guard let path else { return nil }
            let id = Reading.PageID(book: book, key: path, number: 1)
            return (id, page(id)?.paragraph(for: passage))
        case .sermons:
            guard book == Self.spurgeon, let sermon = sermons?.preached(book: passage.book, at: at) else { return nil }
            return (Reading.PageID(book: book, key: book.id, number: sermon), nil)
        case .otherBook:
            // Outside the 66: never on a passage of the Bible.
            return nil
        }
    }

    /// Whether a book follows the text of Scripture, page by page, so it's linked to the Bible
    /// when opened (Logos's link set): every commentary; a book whose pages each start on a
    /// passage (The Songs of Jesus, a day on a psalm); a classic book whose parts are titled with
    /// passages. Any book can be linked or unlinked by hand.
    func follows(_ id: Reading.BookID) -> Bool {
        if let known = followsCache[id] { return known }
        var answer = false
        switch id.kind {
        case .commentary: answer = true
        case .sermons, .otherBook: answer = false
        case .vault:
            var counts: [Int] = []
            vault.query("""
                SELECT (SELECT COUNT(*) FROM refs r WHERE r.doc=d.id) FROM documents d WHERE d.kind IN ('book','sermon') AND d.collection=?
                """, [id.id]) { counts.append($0.int(0)) }
            let cited = counts.filter { $0 > 0 }.sorted()
            // Most pages cite a few passages each (a day's psalm), not dozens (a chapter of argument).
            answer = counts.count >= 20 && Double(cited.count) >= Double(counts.count) * 0.6 && (cited.isEmpty ? 99 : cited[cited.count / 2]) <= 4
            if !answer {
                // Sermons or chapters titled with their passage (Example Chapel's "Exodus 1:1-14").
                var titles: [String] = []
                vault.query("SELECT title FROM documents WHERE kind IN ('book','sermon') AND collection=? ORDER BY ord LIMIT 200", [id.id]) {
                    titles.append($0.text(0))
                }
                answer = titles.count >= 5 && Double(titles.filter { titlePassage($0) != nil }.count) >= Double(titles.count) * 0.4
            }
        case .classic:
            let titles = classic.sectionTitles(book: id.id, most: 200)
            let named = titles.filter { title in
                References.inText(title, books: bible).contains { if case .passage = $0 { true } else { false } }
            }
            answer = titles.count >= 5 && Double(named.count) >= Double(titles.count) * 0.4
        }
        followsCache[id] = answer
        return answer
    }
}
