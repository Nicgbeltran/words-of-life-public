import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Links to a passage from anywhere (the task tracker, Obsidian, Mail, a web page), as Logos's
/// `logosref:Bible.Jn3.16` and ref.ly links are (docs/lanes/bible-compare-links.md):
///
///     wordsoflife://ref/Rom.8.28              a book, chapter and verse, dots between (OSIS's way)
///     wordsoflife://ref/John%203:16-18        any reference the app reads ("Jude 3", "Ps 23", "1 Cor 13:4–7")
///     wordsoflife://ref/bible.64.3.16         Logos's numbers: Genesis 1 … Malachi 39, Matthew 61 … Revelation 87
///     wordsoflife://ref/bible+esv.64.3.16     the same, in a Bible (Logos's data type names it)
///     wordsoflife://ref/Bible.Jn3.16          a logosref's own words
///     …?bible=ESV                             with that Bible on the page (NASB95 when it hasn't the passage)
///     …?window=new                            in a new window (on the Mac and the iPad)
///
/// The passage opens in the reader with its verses selected, and Back returns to where you were.
/// A link that names no passage (or one past a book's end) says what's wrong; it never crashes and
/// never opens something else instead.
struct PassageURL: Equatable {
    var ref: PassageRef
    /// The Bible asked for, as written in the link ("ESV", "esv"); resolved when opened.
    var bible: String?
    var newWindow = false

    enum Parsed: Equatable {
        case open(PassageURL)
        case problem(String)
    }

    #if PUBLIC_EDITION
    static let scheme = "wordsoflife-public"
    #else
    static let scheme = "wordsoflife"
    #endif
    static let host = "ref"

    /// Whether the URL is a passage link at all (else it's another of the app's routes).
    static func isLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host?.lowercased() == host
    }

    /// Nil when the URL isn't a passage link; else the passage, or what's wrong with the link.
    static func parse(_ url: URL, books: [(name: String, chapters: Int)]) -> Parsed? {
        guard isLink(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var path = parts.path
        while path.hasPrefix("/") { path.removeFirst() }
        let items = parts.queryItems ?? []
        func item(_ name: String) -> String? {
            items.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        }
        switch reference(path, books: books) {
        case .problem(let message):
            return .problem(message)
        case .open(var link):
            if let bible = item("bible") ?? item("version") { link.bible = bible }
            link.newWindow = item("window")?.lowercased() == "new"
            return .open(link)
        }
    }

    /// A link's passage, in any of the forms above (without the scheme, host or query).
    static func reference(_ raw: String, books: [(name: String, chapters: Int)]) -> Parsed {
        let text = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .problem("This Words of Life link names no passage. A link looks like wordsoflife://ref/Rom.8.28.") }
        guard text.count <= 200 else { return .problem("This Words of Life link is too long to be a passage.") }
        // Logos's numbers: "bible.64.3.16", "bible+esv.64.3.16-64.3.18".
        if let logos = logos(text) {
            switch logos {
            case .failure(let problem): return .problem(problem.message)
            case .success(let found):
                guard let book = books.first(where: { $0.name == found.ref.book }) else {
                    return .problem("Your library hasn’t \(found.ref.book) yet, so this link can’t open.")
                }
                if let message = References.check(found.ref, book) { return .problem("This link’s passage can’t be opened: \(message)") }
                return .open(PassageURL(ref: found.ref, bible: found.bible))
            }
        }
        var words = text
        // A logosref's own words: "Bible.Jn3.16", "Bible.Ro8.28-30".
        if let range = words.range(of: #"^bible\.(?=[1-3]?[A-Za-z])"#, options: [.regularExpression, .caseInsensitive]) {
            words.removeSubrange(range)
        }
        words = words.replacingOccurrences(of: "_", with: " ")
        // OSIS and Logos's compact forms: "Rom.8.28", "1Cor.13.4-7", "Jn3.16", "Rom.8.28-Rom.8.30".
        if !words.contains(" "), let book = words.range(of: #"^[1-3]?[A-Za-z]+\.?(?=\d)"#, options: .regularExpression) {
            var head = String(words[book])
            if head.hasSuffix(".") { head.removeLast() }
            var rest = String(words[book.upperBound...])
            // The book again after the dash ("-Rom.8.30") is the same book.
            rest = rest.replacingOccurrences(of: #"-[1-3]?[A-Za-z]+\.?(?=\d)"#, with: "-", options: .regularExpression)
            words = head + " " + rest
        }
        switch References.parse(words, books: books) {
        case .passage(let ref)?: return .open(PassageURL(ref: ref))
        case .problem(let message)?: return .problem("This link’s passage can’t be opened: \(message)")
        case nil: return .problem(problem(text, books: books))
        }
    }

    private static func problem(_ text: String, books: [(name: String, chapters: Int)]) -> String {
        "“\(text.prefix(60))” isn’t a passage Words of Life can open. A link looks like wordsoflife://ref/Rom.8.28 or wordsoflife://ref/John%203:16."
    }

    /// A passage found by Logos's numbers, and the Bible its data type names.
    struct Logos: Equatable {
        var ref: PassageRef
        var bible: String?
    }

    struct LogosProblem: Error, Equatable {
        var message: String
    }

    /// Logos's book numbers: Genesis 1 to Malachi 39, its Apocrypha 40 to 60, Matthew 61 to Revelation 87.
    static func logosBook(_ number: Int) -> Result<String, LogosProblem> {
        switch number {
        case 1...39: return .success(LinksOut.books[number - 1])
        case 61...87: return .success(LinksOut.books[39 + number - 61])
        case 40...60:
            return .failure(LogosProblem(message: "Logos’s book \(number) is outside the 66; open it from the Bible menu’s Books Outside the 66…."))
        default:
            return .failure(LogosProblem(message: "Logos has no book \(number): Genesis is 1, Malachi 39, Matthew 61, Revelation 87."))
        }
    }

    /// "bible.64.3.16", "bible+esv.64.3.16", "bible.64.3.16-18", "bible.64.3.16-4.2", "bible.64.3.16-64.3.18",
    /// "bible.19.23" (a chapter); nil when the text isn't in Logos's form at all.
    static func logos(_ text: String) -> Result<Logos, LogosProblem>? {
        let pattern = #"^bible(?:\+([A-Za-z0-9]+))?\.(\d+)\.(\d+)(?:\.(\d+))?(?:-(\d+)(?:\.(\d+))?(?:\.(\d+))?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        func number(_ i: Int) -> Int? { group(i).flatMap { Int($0) } }
        guard let bookNumber = number(2), let chapter = number(3) else { return nil }
        let name: String
        switch logosBook(bookNumber) {
        case .success(let found): name = found
        case .failure(let problem): return .failure(problem)
        }
        let verse = number(4)
        var ref = PassageRef(book: name, chapter: chapter, verse: verse)
        // After the dash: up to three numbers, read from the right (verse; chapter.verse; book.chapter.verse).
        let tail = [number(5), number(6), number(7)].compactMap { $0 }
        switch tail.count {
        case 1:
            if verse != nil { ref.endVerse = tail[0] } else { ref.endChapter = tail[0] }
        case 2:
            if verse != nil { ref.endChapter = tail[0]; ref.endVerse = tail[1] } else {
                // "bible.19.23-19.24": two chapters of a book.
                guard tail[0] == bookNumber else { return .failure(LogosProblem(message: "A passage in a link stays in one book.")) }
                ref.endChapter = tail[1]
            }
        case 3:
            guard tail[0] == bookNumber else { return .failure(LogosProblem(message: "A passage in a link stays in one book.")) }
            ref.endChapter = tail[1]
            ref.endVerse = tail[2]
        default: break
        }
        if ref.endChapter == ref.chapter { ref.endChapter = nil }
        if ref.endVerse != nil, ref.endVerse == ref.verse, ref.endChapter == nil { ref.endVerse = nil }
        return .success(Logos(ref: ref, bible: group(1)?.uppercased()))
    }

    // MARK: Making links

    /// The link to a passage, readable as written: wordsoflife://ref/Romans.8.28-30, with `?bible=ESV`
    /// for another Bible on the page.
    static func link(_ ref: PassageRef, bible: String? = nil) -> URL {
        var path = "/" + ref.book.replacingOccurrences(of: " ", with: "") + ".\(ref.chapter)"
        if let verse = ref.verse { path += ".\(verse)" }
        if let end = ref.endChapter {
            path += "-\(end)" + (ref.endVerse.map { ".\($0)" } ?? "")
        } else if let end = ref.endVerse, end != ref.verse {
            path += "-\(end)"
        }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.path = path
        if let bible, !bible.isEmpty, bible != AppModel.studyBible { parts.queryItems = [URLQueryItem(name: "bible", value: bible)] }
        return parts.url!
    }

    /// The Bible a link asks for, among those the library holds (by id or short name, any case);
    /// "NASB95" for the study text; nil when the library hasn't it.
    static func bible(_ wanted: String, offered: [OpenLibrary.Source]) -> String? {
        let w = wanted.lowercased()
        if w == AppModel.studyBible.lowercased() || w == "nasb" { return AppModel.studyBible }
        return offered.first { $0.id.lowercased() == w || $0.short.lowercased() == w }?.id
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension AppModel {
    /// A passage link opened in this window: its Bible on the page if asked for (and held), then
    /// the passage selected, with Back to where you were.
    func openPassageLink(_ link: PassageURL) {
        if let wanted = link.bible {
            if let id = PassageURL.bible(wanted, offered: openLibrary.readingChoices()) {
                readBible(id)
            } else {
                message = "The link asks for \(wanted), which your library hasn’t: \(StudyBible.id) on the page"
            }
        }
        show(link.ref)
    }

    /// A passage link (wordsoflife://ref/…) for this window, or what's wrong with it. False when the
    /// URL isn't a passage link (another of the app's routes).
    @discardableResult
    func openPassageURL(_ url: URL) -> Bool {
        guard let parsed = PassageURL.parse(url, books: books.map { (name: $0.name, chapters: $0.chapters) }) else { return false }
        switch parsed {
        case .open(let link): openPassageLink(link)
        case .problem(let message): problem = message
        }
        return true
    }

    /// The link to the selected verses (NASB95's whole verses on another Bible's page, which the
    /// link names); nil for a book's words or no selection.
    func selectionLink() -> (url: URL, reference: String)? {
        guard surface == nil, let anchor = selectedAnchor(), anchor.isScripture else { return nil }
        let ref = PassageRef(book: anchor.book, chapter: anchor.chapter, verse: anchor.start, endVerse: anchor.end != anchor.start ? anchor.end : nil)
        let bible = shownBible?.source
        return (PassageURL.link(ref, bible: bible?.id), ref.formatted + (bible.map { " \($0.short)" } ?? ""))
    }

    /// Copy link to passage (the selection bar's More menu): the link as plain text, and as a link
    /// named by its reference for apps that take rich text (Notes, Mail; Obsidian makes it
    /// [Romans 8:28](wordsoflife://ref/Romans.8.28)).
    func copyPassageLink() {
        guard let found = selectionLink() else { return }
        PassageURL.write(found.url, named: found.reference)
        message = StudyBible.isPublicEdition ? "Copied a link to \(found.reference). It opens here from Mail, Notes or anywhere"
            : "Copied a link to \(found.reference). It opens here from the task tracker, Obsidian, Mail or anywhere"
    }
}

extension PassageURL {
    /// The link on the pasteboard: plain text, a URL, and HTML naming it by its reference.
    static func html(_ url: URL, named name: String) -> String {
        let safeHref = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let safeName = name
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return "<a href=\"\(safeHref)\">\(safeName)</a>"
    }

    #if os(macOS)
    static func write(_ url: URL, named name: String, to board: NSPasteboard = .general) {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .string)
        item.setString(url.absoluteString, forType: .URL)
        item.setString(html(url, named: name), forType: .html)
        board.writeObjects([item])
    }
    #else
    static func write(_ url: URL, named name: String, to board: UIPasteboard = .general) {
        board.items = [[UTType.utf8PlainText.identifier: url.absoluteString,
                        UTType.url.identifier: url,
                        UTType.html.identifier: Data(html(url, named: name).utf8)]]
    }
    #endif
}
