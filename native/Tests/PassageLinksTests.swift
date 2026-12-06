import XCTest
import SwiftUI

/// References as links everywhere (docs/lanes/passage-links.md): the scanner (`References.scan`),
/// the links it makes, the hover's timing and the preview's Bible. Made-up sentences only.
final class PassageLinksTests: XCTestCase {
    private var books: [(name: String, chapters: Int)] = []

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: PassageLinksTests.self).url(forResource: "reference-cases", withExtension: "json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        books = try XCTUnwrap(cases["books"] as? [[Any]]).map { (name: $0[0] as! String, chapters: $0[1] as! Int) }
    }

    private func passage(_ text: String) -> PassageRef? {
        if case .passage(let ref)? = References.parse(text, books: books) { return ref }
        return nil
    }

    /// The text with each link written [words=passage] (and @VERSION).
    private func marked(_ text: String, _ found: [References.Found]) -> String {
        let ns = text as NSString
        var out = "", at = 0
        for f in found {
            out += ns.substring(with: NSRange(location: at, length: f.range.location - at))
            out += "[\(ns.substring(with: f.range))=\(f.passage.formatted)" + (f.version.map { "@\($0)" } ?? "") + "]"
            at = NSMaxRange(f.range)
        }
        return out + ns.substring(from: at)
    }

    func testTheSwiftOnlyCases() throws {
        let url = try XCTUnwrap(Bundle(for: PassageLinksTests.self).url(forResource: "reference-scan-cases", withExtension: "json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(file["cases"] as? [[String: String]])
        XCTAssertGreaterThan(cases.count, 50)
        for c in cases {
            let text = try XCTUnwrap(c["text"])
            let options: References.ScanOptions = switch c["options"] {
            case "lists": .lists
            case "plain": []
            default: .prose
            }
            let context = c["context"].flatMap { passage($0) }
            if c["context"] != nil { XCTAssertNotNil(context, "context \(c["context"]!)") }
            let found = References.scan(text, books: books, context: context, options: options)
            XCTAssertEqual(marked(text, found), c["expect"], text)
        }
    }

    /// Everything `References.inText` links (tests/reference-cases.json's prose cases, ModelTests),
    /// the scanner links too, at the same words and passages.
    func testTheScannerTakesInWhatInTextFound() {
        let samples = [
            "(Ga 4:5; Ro 8:15,23; 9:4; Eph 1:5) who", "(Is 43:6; 2 Cor 6:18)", "See Ro 8:14-17 and Ro 8:38–9:2.",
            "according to the Spirit.\nRomans 8:4 (NASB95)", "In 1910 at 5:30 the Job",
        ]
        for text in samples {
            var at = 0
            var old: [(NSRange, PassageRef)] = []
            for piece in References.inText(text, books: books) {
                switch piece {
                case .text(let t): at += (t as NSString).length
                case .passage(let label, let ref):
                    old.append((NSRange(location: at, length: (label as NSString).length), ref))
                    at += (label as NSString).length
                }
            }
            let new = References.scan(text, books: books, options: [])
            XCTAssertEqual(new.map(\.range), old.map(\.0), text)
            XCTAssertEqual(new.map(\.passage), old.map(\.1), text)
        }
    }

    /// The shared cases still pass unchanged (the web app's parsers read them too).
    func testTheSharedCasesAreUnchanged() throws {
        let url = try XCTUnwrap(Bundle(for: PassageLinksTests.self).url(forResource: "reference-cases", withExtension: "json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual((cases["cases"] as? [[Any]])?.count, 47)
        XCTAssertNil(References.aliases["jno"], "Swift's extra aliases stay out of shared/book-aliases.json")
        XCTAssertEqual(References.scanBook("Jno", in: books, strict: true)?.name, "John")
        XCTAssertEqual(References.scanBook("Roma", in: books, strict: false)?.name, "Romans")
        XCTAssertNil(References.scanBook("Roma", in: books, strict: true))
    }

    func testKindsAndSuffixes() {
        let found = References.scan("Rom 8:28a; 9:4 and v. 6", books: books, options: .prose)
        XCTAssertEqual(found.map(\.kind), [.full, .continued, .continued])
        XCTAssertEqual(found.first?.suffix, "a")
        let relative = References.scan("See v. 5", books: books, context: passage("John 3"), options: .prose)
        XCTAssertEqual(relative.map(\.kind), [.relative])
    }

    /// Old-style references (the classics: "Zech. xiii. 1") come in through `Reading.oldStyle`.
    func testOldStyleReferencesAreLinkedToo() {
        let text = "As in Zech. xiii. 1 and Rom 8:28."
        let found = PassageLinks.found(in: text, books: books)
        XCTAssertEqual(found.map(\.passage.formatted), ["Zechariah 13:1", "Romans 8:28"])
    }

    // MARK: Links

    func testALinkCarriesItsPassageAndVersion() throws {
        let ref = try XCTUnwrap(passage("Rom 8:28-30"))
        let url = PassageLinks.url(ref, version: "ESV")
        XCTAssertEqual(url.scheme, "wol-passage")
        let target = try XCTUnwrap(PassageLinks.target(of: url))
        XCTAssertEqual(target.passage, ref)
        XCTAssertEqual(target.version, "ESV")
        // The old form, with no version, reads as before.
        XCTAssertEqual(VaultText.passage(from: url), ref)
        XCTAssertNil(PassageLinks.target(of: VaultText.passageURL(ref))?.version)
        XCTAssertNil(PassageLinks.target(of: URL(string: "wol-word://x")!))
    }

    func testProseBecomesLinksKeepingWhatWasThere() throws {
        // A commentary's words, its head bold and a reference already linked (CommentaryText).
        var text = AttributedString("Verse 5. ")
        text.inlinePresentationIntent = .stronglyEmphasized
        var linked = AttributedString("Rom 8:28")
        let old = URL(string: "wol-word://keep")!
        linked.link = old
        text += linked + AttributedString(" and cf. v. 7; see also 12:3 at 5:30 pm.")
        let out = PassageLinks.linking(text, books: books, context: passage("John 3"))
        var links: [(String, URL)] = []
        for run in out.runs { if let link = run.link { links.append((String(out[run.range].characters), link)) } }
        XCTAssertEqual(links.map(\.0), ["Verse 5", "Rom 8:28", "v. 7", "12:3"])
        XCTAssertEqual(links[1].1, old, "a link already there stays")
        XCTAssertEqual(PassageLinks.target(of: links[0].1)?.passage.formatted, "John 3:5")
        // "v. 7" follows the reference before it in the paragraph (Romans 8), not the surface's John 3.
        XCTAssertEqual(PassageLinks.target(of: links[2].1)?.passage.formatted, "Romans 8:7")
        XCTAssertEqual(PassageLinks.target(of: links[3].1)?.passage.formatted, "Romans 12:3")
        XCTAssertEqual(String(out.characters), String(text.characters), "the words never change")
        // The bold head kept its bold.
        XCTAssertEqual(out.runs.first?.inlinePresentationIntent, .stronglyEmphasized)
    }

    func testNoLinksWithoutBooksOrNumbers() {
        XCTAssertEqual(PassageLinks.attributed("Rom 8:28", books: []), AttributedString("Rom 8:28"))
        XCTAssertEqual(PassageLinks.attributed("No numbers at all", books: books), AttributedString("No numbers at all"))
    }

    func testAPassagesVerses() throws {
        let last: (String, Int) -> Int? = { _, _ in 39 }
        XCTAssertEqual(PassageLinks.verses(try XCTUnwrap(passage("Rom 8:28-30")), lastVerse: last),
                       Daily.Passage(book: "Romans", chapter: 8, start: 28, end: 30))
        XCTAssertEqual(PassageLinks.verses(try XCTUnwrap(passage("Rom 8")), lastVerse: last),
                       Daily.Passage(book: "Romans", chapter: 8, start: 1, end: 39))
        XCTAssertEqual(PassageLinks.verses(try XCTUnwrap(passage("Rom 8:38-9:2")), lastVerse: last),
                       Daily.Passage(book: "Romans", chapter: 8, start: 38, end: 39))
    }

    // MARK: Hover

    func testAPreviewShowsAQuarterSecondAfterThePointerArrives() {
        var m = PassageHoverMachine<Int>()
        m.pointer(over: 1, at: 0)
        m.tick(at: 0.2)
        XCTAssertNil(m.shown)
        XCTAssertEqual(m.nextChange ?? 0, 0.25, accuracy: 0.001)
        m.tick(at: 0.25)
        XCTAssertEqual(m.shown, 1)
        XCTAssertNil(m.nextChange)
    }

    func testPassingOverAReferenceShowsNothing() {
        var m = PassageHoverMachine<Int>()
        m.pointer(over: 1, at: 0)
        m.pointer(over: nil, at: 0.1)
        m.tick(at: 0.5)
        XCTAssertNil(m.shown)
    }

    func testItHidesAfterThePointerLeavesUnlessItGoesIntoThePreview() {
        var m = PassageHoverMachine<Int>()
        m.pointer(over: 1, at: 0)
        m.tick(at: 0.3)
        m.pointer(over: nil, at: 1)
        m.tick(at: 1.2)
        XCTAssertEqual(m.shown, 1, "still there 200 ms after leaving")
        m.tick(at: 1.3)
        XCTAssertNil(m.shown, "gone 300 ms after leaving")

        // Into the preview within the 300 ms: it stays, however long.
        m.pointer(over: 1, at: 2)
        m.tick(at: 2.3)
        m.pointer(over: nil, at: 3)
        m.pointer(inPreview: true, at: 3.1)
        m.tick(at: 9)
        XCTAssertEqual(m.shown, 1)
        // Out of the preview, not back on the reference: gone 300 ms later.
        m.pointer(inPreview: false, at: 10)
        m.tick(at: 10.29)
        XCTAssertEqual(m.shown, 1)
        m.tick(at: 10.3)
        XCTAssertNil(m.shown)
    }

    func testBackOnTheReferenceKeepsIt() {
        var m = PassageHoverMachine<Int>()
        m.pointer(over: 1, at: 0)
        m.tick(at: 0.25)
        m.pointer(over: nil, at: 1)
        m.pointer(over: 1, at: 1.2)
        m.tick(at: 2)
        XCTAssertEqual(m.shown, 1)
    }

    func testAnotherReferenceTakesOverAfterItsDelay() {
        var m = PassageHoverMachine<Int>()
        m.pointer(over: 1, at: 0)
        m.tick(at: 0.25)
        m.pointer(over: 2, at: 1)
        m.tick(at: 1.2)
        XCTAssertEqual(m.shown, 1)
        m.tick(at: 1.25)
        XCTAssertEqual(m.shown, 2)
    }

    func testATapShowsAtOnceAndClosing() {
        var m = PassageHoverMachine<Int>()
        m.show(3)
        XCTAssertEqual(m.shown, 3)
        m.tick(at: 100)
        XCTAssertEqual(m.shown, 3, "a tapped preview stays until it's closed")
        m.show(nil)
        XCTAssertNil(m.shown)
    }

    // MARK: Surfaces

    func testASurfacesOwnPassage() {
        XCTAssertEqual(PassageLinks.context("John", 3), PassageRef(book: "John", chapter: 3))
        XCTAssertEqual(PassageLinks.context("John", 3, verse: 5, last: 8), PassageRef(book: "John", chapter: 3, verse: 5, endVerse: 8))
        // A commentary's chapter as a whole (0) and "from verse 4 on" (999).
        XCTAssertEqual(PassageLinks.context("John", 3, verse: 0, last: 999), PassageRef(book: "John", chapter: 3))
        XCTAssertEqual(PassageLinks.context("John", 3, verse: 4, last: 999), PassageRef(book: "John", chapter: 3, verse: 4))
        XCTAssertNil(PassageLinks.context("John", 0))
        // A note's: its verses in NASB95; none for a note on a book's words.
        var anchor = Anchor(book: "Romans", chapter: 8, start: 28, end: 30, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        XCTAssertEqual(PassageLinks.context(of: anchor), PassageRef(book: "Romans", chapter: 8, verse: 28, endVerse: 30))
        anchor.resource = "book:institutes"
        XCTAssertNil(PassageLinks.context(of: anchor))
    }

    /// PassageText's Text: each reference its own marked piece, the words between whole, a link
    /// over bold and plain runs one piece; links that aren't passages (a Greek word) left in the words.
    func testPassageTextsPieces() {
        var text = AttributedString("See ")
        var bold = AttributedString("Rom 8")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var plain = AttributedString(":28")
        let url = PassageLinks.url(PassageRef(book: "Romans", chapter: 8, verse: 28))
        bold.link = url
        plain.link = url
        var greek = AttributedString(" and ἀγάπη ")
        greek.link = URL(string: "wol-word://G26")
        text += bold + plain + greek + AttributedString("too.")
        let pieces = PassageText.pieces(text)
        XCTAssertEqual(pieces.map { String($0.text.characters) }, ["See ", "Rom 8:28", " and ἀγάπη too."])
        XCTAssertEqual(pieces.map(\.url), [nil, url, nil])
        XCTAssertEqual(PassageText.pieces(AttributedString("No references")).count, 1)
    }

    /// A book's or commentary's page (BookText): the references its reading didn't link ("v. 5"
    /// against the entry's verses) become targets too, and no tooltip stands in for the preview.
    func testABookPageLinksWhatItsReadingDidNot() {
        let entry = PassageRef(book: "John", chapter: 3, verse: 3)
        let elsewhere = PassageRef(book: "John", chapter: 19, verse: 26)
        let words = "In v. 5 see Jn 19:26; Rom 8:28a too."
        let paragraphs = [Reading.Paragraph(kind: .label, text: "Verse 3", on: entry),
                          .init(kind: .text, text: words, refs: [Reading.Link(range: NSRange(location: 12, length: 8), passage: elsewhere)], on: entry)]
        let page = Reading.Page(id: Reading.PageID(book: .init(kind: .commentary, id: "c"), key: "John", number: 3), bookTitle: "C",
                                author: "C", title: "John 3", path: [], paragraphs: paragraphs, previous: nil, next: nil, credit: "",
                                sha256: Reading.hash(paragraphs))
        let layout = ChapterLayout(page: page, marks: [], notes: [], fontSize: 16, dark: false, books: books)
        var passages: [String] = []
        var tooltips = 0
        layout.text.enumerateAttribute(ChapterLayout.targetKey, in: NSRange(location: 0, length: layout.text.length)) { value, range, _ in
            guard case .passage(let ref)? = ChapterLayout.target(value) else { return }
            passages.append("\((layout.text.string as NSString).substring(with: range))=\(ref.formatted)")
        }
        layout.text.enumerateAttribute(.toolTip, in: NSRange(location: 0, length: layout.text.length)) { value, _, _ in if value != nil { tooltips += 1 } }
        XCTAssertEqual(passages, ["Verse 3=John 3:3", "v. 5=John 3:5", "Jn 19:26=John 19:26", "Rom 8:28a=Romans 8:28"])
        XCTAssertEqual(tooltips, 0)
        // Without the books (an older caller), the page's own links only, as before.
        let plain = ChapterLayout(page: page, marks: [], notes: [], fontSize: 16, dark: false)
        XCTAssertEqual(plain.targets.filter { if case .passage = $0 { true } else { false } }.count, 2)
    }

    // MARK: The note editor

    /// References typed in a note turn blue once something follows them (a space, a mark), never
    /// while the cursor is in or just after them; display attributes only, the words unchanged.
    @MainActor
    func testTypedReferencesColourOnceFinished() {
        let links = LiveStyle.Links(books: books, context: PassageRef(book: "John", chapter: 3))
        let text = "Compare Rom 8:28 and v. 5"
        // The cursor at the end, still typing "v. 5": only Rom 8:28 is coloured.
        XCTAssertEqual(LiveStyle.references(in: text, links: links, caret: (text as NSString).length).map(\.range),
                       [NSRange(location: 8, length: 8)])
        // A space after it: both.
        XCTAssertEqual(LiveStyle.references(in: text + " ", links: links, caret: (text as NSString).length + 1).count, 2)
        // The cursor inside Rom 8:28 (editing it): it waits.
        XCTAssertEqual(LiveStyle.references(in: text + ".", links: links, caret: 12).map(\.range), [NSRange(location: 21, length: 4)])

        let storage = NSTextStorage(string: "**See** Rom 8:28. Ps 23 too.")
        LiveStyle.apply(to: storage, links: links, caret: nil)
        XCTAssertEqual(storage.string, "**See** Rom 8:28. Ps 23 too.", "the words never change")
        var linked: [String] = []
        storage.enumerateAttribute(LiveStyle.passageKey, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let url = value as? URL { linked.append("\((storage.string as NSString).substring(with: range))=\(PassageLinks.target(of: url)!.passage.formatted)") }
        }
        XCTAssertEqual(linked, ["Rom 8:28=Romans 8:28", "Ps 23=Psalms 23"], "a chapter alone counts in his own words")
        // No links given (the editor without a model): nothing coloured, as before.
        let bare = NSTextStorage(string: "See Rom 8:28.")
        LiveStyle.apply(to: bare, links: nil, caret: nil)
        XCTAssertNil(bare.attribute(LiveStyle.passageKey, at: 5, effectiveRange: nil))
    }

    @MainActor
    func testLeavingAReferenceRestylesIt() {
        let state = LiveLinkState()
        state.links = LiveStyle.Links(books: books, context: nil)
        let storage = NSTextStorage(string: "See Rom 8:28")
        state.restyle(storage, selection: NSRange(location: 12, length: 0))
        XCTAssertNil(storage.attribute(LiveStyle.passageKey, at: 5, effectiveRange: nil), "still being typed")
        XCTAssertFalse(state.needsRestyle(storage.string, selection: NSRange(location: 12, length: 0)))
        XCTAssertTrue(state.needsRestyle(storage.string, selection: NSRange(location: 0, length: 0)), "the cursor left it")
        state.restyle(storage, selection: NSRange(location: 0, length: 0))
        XCTAssertNotNil(storage.attribute(LiveStyle.passageKey, at: 5, effectiveRange: nil))
    }

    /// The editor a test makes (LiveTextView.make, no model) colours nothing and stores the words as typed.
    @MainActor
    func testTheEditorKeepsTheWordsAsTyped() {
        #if os(macOS)
        final class Delegate: NSObject, NSTextViewDelegate {}
        let delegate = Delegate()
        let view = LiveTextView.make(text: "See Rom 8:28 and v. 5", delegate: delegate, handle: nil)
        view.links.links = LiveStyle.Links(books: books, context: PassageRef(book: "John", chapter: 3))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.restyle()
        XCTAssertEqual(view.string, "See Rom 8:28 and v. 5")
        XCTAssertNotNil(view.textStorage?.attribute(LiveStyle.passageKey, at: 18, effectiveRange: nil))
        #endif
    }

    // MARK: The preview's Bible

    func testThePreviewsBible() {
        let held = ["ESV": "ESV", "KJV": "KJV", "BSB": "BSB"]
        XCTAssertEqual(PreviewBible.choose(version: nil, chosen: "NASB95", held: held), "NASB95")
        XCTAssertEqual(PreviewBible.choose(version: "ESV", chosen: "NASB95", held: held), "ESV", "the version written wins")
        XCTAssertEqual(PreviewBible.choose(version: "NIV", chosen: "KJV", held: held), "KJV", "one not held: the chosen one")
        XCTAssertEqual(PreviewBible.choose(version: "NIV", chosen: "NASB95", held: held), "NASB95")
        XCTAssertEqual(PreviewBible.choose(version: "NASB", chosen: "KJV", held: held), "NASB95")
        XCTAssertEqual(PreviewBible.choose(version: nil, chosen: "WEB", held: held), "NASB95", "a choice no longer held")
    }
}
