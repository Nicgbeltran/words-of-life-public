import SwiftData
import XCTest
#if os(macOS)
import AppKit
#endif

/// Passage links (Model/PassageURL.swift): every form a link takes, Logos's book numbers, a Bible
/// and a new window asked for, malformed links answered with a message, links made from a passage
/// read back the same, and a link opened in the app with Back to where it was.
final class PassageURLTests: XCTestCase {
    /// The 66 books with their chapter counts (no Scripture).
    static let books: [(name: String, chapters: Int)] = {
        let chapters = [50, 40, 27, 36, 34, 24, 21, 4, 31, 24, 22, 25, 29, 36, 10, 13, 10, 42, 150, 31, 12, 8, 66, 52, 5, 48, 12, 14, 3, 9, 1, 4,
                        7, 3, 3, 3, 2, 14, 4, 28, 16, 24, 21, 28, 16, 16, 13, 6, 6, 4, 4, 5, 3, 6, 4, 3, 1, 13, 5, 5, 3, 5, 1, 1, 1, 22]
        return Array(zip(LinksOut.books, chapters)).map { (name: $0.0, chapters: $0.1) }
    }()

    func parsed(_ text: String) -> PassageURL.Parsed? {
        PassageURL.parse(URL(string: text)!, books: Self.books)
    }

    func ref(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> PassageRef? {
        guard case .open(let link)? = parsed(text) else {
            XCTFail("\(text) didn't open: \(String(describing: parsed(text)))", file: file, line: line)
            return nil
        }
        return link.ref
    }

    func problem(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
        guard case .problem(let message)? = parsed(text) else {
            XCTFail("\(text) wasn't refused: \(String(describing: parsed(text)))", file: file, line: line)
            return nil
        }
        return message
    }

    func testTheFormsALinkTakes() {
        XCTAssertEqual(ref("wordsoflife://ref/Rom.8.28")?.formatted, "Romans 8:28")
        XCTAssertEqual(ref("wordsoflife://ref/John%203:16-18")?.formatted, "John 3:16–18")
        XCTAssertEqual(ref("wordsoflife://ref/1Cor.13.4-7")?.formatted, "1 Corinthians 13:4–7")
        XCTAssertEqual(ref("wordsoflife://ref/Rom.8.28-Rom.8.30")?.formatted, "Romans 8:28–30")
        XCTAssertEqual(ref("wordsoflife://ref/Rom.8.38-9.2")?.formatted, "Romans 8:38–9:2")
        XCTAssertEqual(ref("wordsoflife://ref/Jude.3")?.formatted, "Jude 1:3", "a one-chapter book's number is its verse")
        XCTAssertEqual(ref("wordsoflife://ref/Ps.23")?.formatted, "Psalms 23")
        XCTAssertEqual(ref("wordsoflife://ref/Song_of_Solomon.2.1")?.formatted, "Song of Solomon 2:1")
        // A logosref's own words.
        XCTAssertEqual(ref("wordsoflife://ref/Bible.Jn3.16")?.formatted, "John 3:16")
        XCTAssertEqual(ref("wordsoflife://ref/bible.Ro8.28-30")?.formatted, "Romans 8:28–30")
        // Not a passage link at all: another of the app's routes, left to them.
        XCTAssertNil(parsed("wordsoflife://prayer/open"))
        XCTAssertNil(parsed("https://ref.ly/Rom8.28"))
    }

    func testLogosNumbersMatthewIs61() {
        XCTAssertEqual(ref("wordsoflife://ref/bible.64.3.16")?.formatted, "John 3:16")
        XCTAssertEqual(ref("wordsoflife://ref/bible.61.5.3")?.formatted, "Matthew 5:3")
        XCTAssertEqual(ref("wordsoflife://ref/bible.66.8.28")?.formatted, "Romans 8:28")
        XCTAssertEqual(ref("wordsoflife://ref/bible.87.22.21")?.formatted, "Revelation 22:21")
        XCTAssertEqual(ref("wordsoflife://ref/bible.1.1.1")?.formatted, "Genesis 1:1")
        XCTAssertEqual(ref("wordsoflife://ref/bible.39.4.6")?.formatted, "Malachi 4:6")
        XCTAssertEqual(ref("wordsoflife://ref/bible.19.23")?.formatted, "Psalms 23")
        XCTAssertEqual(ref("wordsoflife://ref/bible.64.3.16-18")?.formatted, "John 3:16–18")
        XCTAssertEqual(ref("wordsoflife://ref/bible.64.3.16-4.2")?.formatted, "John 3:16–4:2")
        XCTAssertEqual(ref("wordsoflife://ref/bible.64.3.16-64.3.18")?.formatted, "John 3:16–18")
        XCTAssertEqual(ref("wordsoflife://ref/bible.19.23-19.24")?.formatted, "Psalms 23–24")
        // Logos's data type names a Bible.
        guard case .open(let link)? = parsed("wordsoflife://ref/bible+esv.64.3.16") else { return XCTFail() }
        XCTAssertEqual(link.ref.formatted, "John 3:16")
        XCTAssertEqual(link.bible, "ESV")
        // Its Apocrypha, 40 to 60, are outside the 66; no book past 87.
        XCTAssertTrue(problem("wordsoflife://ref/bible.45.1.1")?.contains("outside the 66") == true)
        XCTAssertTrue(problem("wordsoflife://ref/bible.99.1.1")?.contains("Matthew 61") == true)
        XCTAssertTrue(problem("wordsoflife://ref/bible.64.3.16-65.1.1")?.contains("one book") == true)
        XCTAssertTrue(problem("wordsoflife://ref/bible.64.30.1")?.contains("21 chapters") == true)
    }

    func testABibleAndANewWindowAskedFor() {
        guard case .open(let link)? = parsed("wordsoflife://ref/Rom.8.28?bible=ESV&window=new") else { return XCTFail() }
        XCTAssertEqual(link.ref.formatted, "Romans 8:28")
        XCTAssertEqual(link.bible, "ESV")
        XCTAssertTrue(link.newWindow)
        guard case .open(let plain)? = parsed("wordsoflife://ref/Rom.8.28?window=same") else { return XCTFail() }
        XCTAssertFalse(plain.newWindow)
        XCTAssertNil(plain.bible)
        let offered = [OpenLibrary.Source(id: "ESV", kind: "translation", name: "Made-up", short: "ESV", licence: ""),
                       OpenLibrary.Source(id: "DRA", kind: "translation", name: "Made-up", short: "Douay", licence: "")]
        XCTAssertEqual(PassageURL.bible("esv", offered: offered), "ESV")
        XCTAssertEqual(PassageURL.bible("douay", offered: offered), "DRA")
        XCTAssertEqual(PassageURL.bible("nasb", offered: offered), "NASB95")
        XCTAssertNil(PassageURL.bible("XYZ", offered: offered))
    }

    func testMalformedLinksSayWhatsWrong() {
        XCTAssertTrue(problem("wordsoflife://ref/")?.contains("names no passage") == true)
        XCTAssertTrue(problem("wordsoflife://ref")?.contains("names no passage") == true)
        XCTAssertTrue(problem("wordsoflife://ref/Hezekiah.1.1")?.contains("isn’t a passage") == true)
        XCTAssertTrue(problem("wordsoflife://ref/Rom.99.1")?.contains("16 chapters") == true)
        XCTAssertTrue(problem("wordsoflife://ref/Rom.8.0")?.contains("start at 1") == true)
        XCTAssertNotNil(problem("wordsoflife://ref/%E2%80%A6%25%25"))
        XCTAssertNotNil(problem("wordsoflife://ref/" + String(repeating: "Rom", count: 100)))
        XCTAssertNotNil(problem("wordsoflife://ref/bible.64"))
        XCTAssertNotNil(problem("wordsoflife://ref/....."))
    }

    func testLinksMadeFromAPassageReadBackTheSame() {
        let refs = [PassageRef(book: "Romans", chapter: 8, verse: 28, endVerse: 30),
                    PassageRef(book: "1 Corinthians", chapter: 13, verse: 4),
                    PassageRef(book: "Song of Solomon", chapter: 2, verse: 1),
                    PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 2),
                    PassageRef(book: "Psalms", chapter: 23),
                    PassageRef(book: "Jude", chapter: 1, verse: 3)]
        XCTAssertEqual(PassageURL.link(refs[0]).absoluteString, "wordsoflife://ref/Romans.8.28-30")
        XCTAssertEqual(PassageURL.link(refs[1]).absoluteString, "wordsoflife://ref/1Corinthians.13.4")
        XCTAssertEqual(PassageURL.link(refs[0], bible: "ESV").absoluteString, "wordsoflife://ref/Romans.8.28-30?bible=ESV")
        XCTAssertEqual(PassageURL.link(refs[0], bible: "NASB95").absoluteString, "wordsoflife://ref/Romans.8.28-30")
        for r in refs {
            XCTAssertEqual(ref(PassageURL.link(r).absoluteString), r, PassageURL.link(r).absoluteString)
        }
        XCTAssertEqual(PassageURL.html(URL(string: "wordsoflife://ref/Romans.8.28")!, named: "Romans 8:28 <ESV>"),
                       "<a href=\"wordsoflife://ref/Romans.8.28\">Romans 8:28 &lt;ESV></a>")
    }

    #if os(macOS)
    func testTheLinkGoesOnAPasteboardAsTextURLAndHTML() {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        let url = PassageURL.link(PassageRef(book: "Romans", chapter: 8, verse: 28))
        PassageURL.write(url, named: "Romans 8:28", to: board)
        XCTAssertEqual(board.string(forType: .string), "wordsoflife://ref/Romans.8.28")
        XCTAssertEqual(board.string(forType: .URL), "wordsoflife://ref/Romans.8.28")
        XCTAssertEqual(board.string(forType: .html), "<a href=\"wordsoflife://ref/Romans.8.28\">Romans 8:28</a>")
    }
    #endif
}

/// A link opened in a window: the passage selected, Back to where it was, the Bible asked for on
/// the page, a malformed one a message; and the selection's own link.
@MainActor
final class PassageLinkOpeningTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        // A second chapter of the made-up book, so a link can jump and Back return.
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2")
            .replacingOccurrences(of: "# Example 1", with: "# Example 2").replacingOccurrences(of: "Example 1:", with: "Example 2:")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        // No library of other Bibles (a folder with none in it).
        let empty = FileManager.default.temporaryDirectory.appending(path: "wol-links-\(UUID().uuidString)", directoryHint: .isDirectory)
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             openLibrary: OpenLibrary(folder: empty))
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testALinkOpensThePassageWithBack() throws {
        let model = makeModel()
        model.showToday()
        XCTAssertTrue(model.openPassageURL(URL(string: "wordsoflife://ref/Example.2.2-4")!))
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 2))
        XCTAssertEqual(model.selection, .init(start: 2, end: 4))
        XCTAssertFalse(model.showingToday, "the reader comes forward")
        XCTAssertEqual(model.backStack.last?.location, .init(book: "Example", chapter: 1))
        model.goBack()
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
        // Another of the app's routes isn't taken.
        XCTAssertFalse(model.openPassageURL(URL(string: "wordsoflife://prayer/open")!))
    }

    func testAMalformedLinkIsAMessageNotAJump() {
        let model = makeModel()
        XCTAssertTrue(model.openPassageURL(URL(string: "wordsoflife://ref/Example.9.1")!))
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
        XCTAssertTrue(model.problem?.contains("Example has 2 chapters") == true, model.problem ?? "")
        model.problem = nil
        XCTAssertTrue(model.openPassageURL(URL(string: "wordsoflife://ref/Nowhere.1.1")!))
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
    }

    func testABibleTheLibraryHasntIsSaid() {
        let model = makeModel()
        XCTAssertTrue(model.openPassageURL(URL(string: "wordsoflife://ref/Example.1.2?bible=XYZ")!))
        XCTAssertEqual(model.readerOptions.bible, "")
        XCTAssertTrue(model.message?.contains("XYZ") == true)
        XCTAssertEqual(model.selection, .init(start: 2, end: 2))
    }

    func testTheSelectionsLink() throws {
        let model = makeModel()
        XCTAssertNil(model.selectionLink())
        // Words within verses: the link names the whole verses.
        model.selection = .init(start: 1, end: 2, startOffset: 3, endOffset: 5)
        let found = try XCTUnwrap(model.selectionLink())
        XCTAssertEqual(found.url.absoluteString, "wordsoflife://ref/Example.1.1-2")
        XCTAssertEqual(found.reference, "Example 1:1–2")
    }
}
