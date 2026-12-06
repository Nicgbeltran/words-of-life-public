import XCTest

/// Lane listen-links (docs/lanes/listen-links.md): a book's words can link out to a web page (a
/// BibleProject episode's "Listen on bibleproject.com"), read from the books file's `{"w", "u"}` span,
/// made a paragraph's web link, and drawn as a `.web` target the book reader opens. Made-up text only.
final class ListenLinksTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "listen-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// The books file's format: zlib-compressed JSON, as server/books.py writes it.
    private func body(_ rows: [[String: Any]]) throws -> Data {
        OwnBookReader.zlib(try JSONSerialization.data(withJSONObject: rows))
    }

    private let page = "https://bibleproject.com/podcasts/a-made-up-episode/"

    func testTheBooksFileSpanIsAWebLinkOnlyForAWebPage() throws {
        let blocks = Sermons.blocks(try body([
            ["t": "p", "s": [["i": "BibleProject · 2026-11-09 · "], ["w": "Listen on bibleproject.com", "u": page]]],
            ["t": "p", "s": ["Other ", ["w": "not a page", "u": "javascript:alert(1)"], " and ", ["w": "nor this", "u": "wol://x"], "."]],
        ]))
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[0].spans, [.italic("BibleProject · 2026-11-09 · "), .web("Listen on bibleproject.com", URL(string: page)!)])
        XCTAssertEqual(blocks[0].plain, "BibleProject · 2026-11-09 · Listen on bibleproject.com")
        // Any other address keeps its words, never a link.
        XCTAssertEqual(blocks[1].spans, [.text("Other "), .text("not a page"), .text(" and "), .text("nor this"), .text(".")])
    }

    func testAParagraphKeepsItsWebLinkWhereItsWordsAre() {
        let shelf = ReadingShelf(classic: Books(folder: folder.appending(path: "none")), vault: VaultData(folder: folder.appending(path: "none")),
                                 library: OpenLibrary(folder: folder))
        let block = Sermons.Block(kind: "p", spans: [.italic("BibleProject · 2026-11-09 · "), .web("Listen on bibleproject.com", URL(string: page)!)])
        let paragraphs = shelf.paragraphs([(offset: 0, block: block)])
        XCTAssertEqual(paragraphs.count, 1)
        let p = paragraphs[0]
        XCTAssertEqual(p.text, "BibleProject · 2026-11-09 · Listen on bibleproject.com")
        XCTAssertEqual(p.webs, [Reading.WebLink(range: NSRange(location: ("BibleProject · 2026-11-09 · " as NSString).length, length: 26),
                                                url: URL(string: page)!)])
        XCTAssertEqual((p.text as NSString).substring(with: p.webs[0].range), "Listen on bibleproject.com")
        XCTAssertTrue(p.refs.isEmpty)
    }

    func testTheBookPageMarksTheLinkForTheReaderToOpen() {
        let words = "BibleProject · 2026-11-09 · Listen on bibleproject.com"
        let link = Reading.WebLink(range: (words as NSString).range(of: "Listen on bibleproject.com"), url: URL(string: page)!)
        let paragraphs = [Reading.Paragraph(kind: .text, text: words, webs: [link]), .init(kind: .text, text: "Jon: Hello there.")]
        let readingPage = Reading.Page(id: Reading.PageID(book: .init(kind: .classic, id: "made-up"), key: "", number: 1), bookTitle: "Made Up",
                                       author: "BibleProject", title: "An Episode", path: [], paragraphs: paragraphs, previous: nil, next: nil,
                                       credit: "", sha256: Reading.hash(paragraphs))
        let layout = ChapterLayout(page: readingPage, marks: [], notes: [], fontSize: 16, dark: false)
        var found: [String] = []
        layout.text.enumerateAttribute(ChapterLayout.targetKey, in: NSRange(location: 0, length: layout.text.length)) { value, range, _ in
            guard case .web(let url)? = ChapterLayout.target(value) else { return }
            found.append("\((layout.text.string as NSString).substring(with: range))=\(url.absoluteString)")
        }
        XCTAssertEqual(found, ["Listen on bibleproject.com=\(page)"])
    }
}
