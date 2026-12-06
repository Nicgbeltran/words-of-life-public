import XCTest
#if os(macOS)
import AppKit
#endif

/// The copy-verses template (Model/VerseCopyTemplate.swift) on made-up verses, the passages read
/// from a made-up library (a verse missing in the source said, never filled), references found in
/// a piece of text, and the Mac's Services (Model/BibleServices.swift) called as AppKit calls them,
/// with pasteboards of their own (never the clipboard).
final class VerseCopyTemplateTests: XCTestCase {
    var library: Library!
    let books: [(name: String, chapters: Int)] = [(name: "Example", chapters: 2)]

    override func setUpWithError() throws {
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2")
            .replacingOccurrences(of: "# Example 1", with: "# Example 2").replacingOccurrences(of: "Example 1:", with: "Example 2:")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
    }

    func chapter(_ book: String, _ number: Int) -> Library.Chapter? { library.chapter(book, number) }

    let made = VerseCopyTemplate.Passage(reference: "Example 1:1–2", verses: [.init(label: "1", text: "Made-up first."),
                                                                              .init(label: "2", text: "Made-up second.")])

    func testTheTemplatesForms() {
        var t = VerseCopyTemplate()
        XCTAssertEqual(t.format(made), "Example 1:1–2 (NASB95)\n¹ Made-up first. ² Made-up second.")
        t.reference = .after
        XCTAssertEqual(t.format(made), "¹ Made-up first. ² Made-up second.\nExample 1:1–2 (NASB95)")
        t.verseNumbers = false
        t.version = false
        t.layout = .versePerLine
        XCTAssertEqual(t.format(made), "Made-up first.\nMade-up second.\nExample 1:1–2")
        // Several passages, a blank line between.
        XCTAssertEqual(VerseCopyTemplate().format([made, made]).components(separatedBy: "\n\n").count, 2)
    }

    func testTheTemplateIsKeptOnTheDevice() {
        let defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!
        XCTAssertEqual(VerseCopyTemplate.load(defaults), VerseCopyTemplate())
        let t = VerseCopyTemplate(reference: .after, verseNumbers: false, version: true, layout: .versePerLine)
        t.save(defaults)
        XCTAssertEqual(VerseCopyTemplate.load(defaults), t)
    }

    func testAPassageFromTheLibraryWithAMissingVerseSaid() throws {
        let found = try VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1, verse: 2, endVerse: 4), chapter: chapter).get()
        XCTAssertEqual(found.reference, "Example 1:2–4")
        XCTAssertEqual(found.verses.map(\.label), ["2", "3", "4"])
        XCTAssertNil(found.verses[1].text, "verse 3 is missing in the source")
        XCTAssertEqual(VerseCopyTemplate().format(found),
                       "Example 1:2–4 (NASB95)\n² Another phrase of grace. [verse 3 is missing in the NASB95 source] ⁴ Grace and gracious words.")
        // A whole chapter; a range run past the chapter's end, read to its last verse.
        XCTAssertEqual(try VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1), chapter: chapter).get().verses.count, 4)
        XCTAssertEqual(try VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1), chapter: chapter).get().reference, "Example 1")
        XCTAssertEqual(try VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1, verse: 2, endVerse: 9), chapter: chapter).get().reference,
                       "Example 1:2–4")
        // Across chapters, the new chapter's first verse named with its chapter.
        let across = try VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1, verse: 4, endChapter: 2, endVerse: 2), chapter: chapter).get()
        XCTAssertEqual(across.verses.map(\.label), ["4", "2:1", "2"])
        XCTAssertEqual(across.reference, "Example 1:4–2:2")
    }

    func testPassagesTheLibraryCantGive() {
        XCTAssertEqual(VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1, verse: 9), chapter: chapter),
                       .failure(.outOfRange("Example 1 has 4 verses.")))
        XCTAssertEqual(VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 3), chapter: chapter), .failure(.notInLibrary("Example 3")))
        XCTAssertEqual(VerseCopyTemplate.passage(PassageRef(book: "Example", chapter: 1), most: 2, chapter: chapter), .failure(.tooLong(2)))
    }

    func testReferencesInAPieceOfText() {
        XCTAssertEqual(VerseCopyTemplate.references(in: "  Example 1:2 ", books: books).map(\.formatted), ["Example 1:2"])
        XCTAssertEqual(VerseCopyTemplate.references(in: "Example 2", books: books).map(\.formatted), ["Example 2"])
        XCTAssertEqual(VerseCopyTemplate.references(in: "See Example 1:2 and Example 2:4 today.", books: books).map(\.formatted),
                       ["Example 1:2", "Example 2:4"])
        XCTAssertEqual(VerseCopyTemplate.references(in: "Example 1\nExample 2", books: books).map(\.formatted), ["Example 1", "Example 2"])
        XCTAssertEqual(VerseCopyTemplate.references(in: "no reference here", books: books), [])
    }

    func testReplacingReferencesInText() throws {
        let t = VerseCopyTemplate()
        // All of the selection one reference: its verses in its place, the spaces round it kept.
        XCTAssertEqual(try t.replacing(in: " Example 1:2\n", books: books, chapter: chapter).get(),
                       " Example 1:2 (NASB95)\n² Another phrase of grace.\n")
        // References in prose, each in place; one that can't be read stays as written.
        XCTAssertEqual(try t.replacing(in: "Read Example 1:4, then Example 1:9.", books: books, chapter: chapter).get(),
                       "Read Example 1:4 (NASB95)\n⁴ Grace and gracious words., then Example 1:9.")
        XCTAssertEqual(t.replacing(in: "nothing here", books: books, chapter: chapter), .failure(.noReference))
        XCTAssertEqual(t.replacing(in: "Example 1:9", books: books, chapter: chapter), .failure(.outOfRange("Example 1 has 4 verses.")))
    }

    #if os(macOS)
    @MainActor
    func provider(clipboard: NSPasteboard, opened: @escaping (PassageRef) -> Void = { _ in }) -> BibleServices {
        BibleServices(books: { [books] in books }, chapter: { [library] book, number in library?.chapter(book, number) },
                      template: { VerseCopyTemplate() }, open: opened, clipboard: clipboard)
    }

    @MainActor
    func testCopyBibleVersesPutsThemOnTheClipboard() {
        let selection = NSPasteboard(name: .init(UUID().uuidString)), clipboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { selection.releaseGlobally(); clipboard.releaseGlobally() }
        selection.clearContents()
        selection.setString("Example 1:1-2", forType: .string)
        var error: NSString?
        provider(clipboard: clipboard).copyBibleVerses(selection, userData: nil, error: &error)
        XCTAssertNil(error)
        XCTAssertEqual(clipboard.string(forType: .string),
                       "Example 1:1–2 (NASB95)\n¹ First phrase, with “punctuation” and <script>literal</script>. ² Another phrase of grace.")
        // The selection itself is left as it was.
        XCTAssertEqual(selection.string(forType: .string), "Example 1:1-2")
        // No reference: an error, and the clipboard untouched.
        selection.clearContents()
        selection.setString("a shopping list", forType: .string)
        provider(clipboard: clipboard).copyBibleVerses(selection, userData: nil, error: &error)
        XCTAssertEqual(error as String?, VerseCopyTemplate.Problem.noReference.message)
        XCTAssertTrue(clipboard.string(forType: .string)?.hasPrefix("Example 1:1–2") == true)
    }

    @MainActor
    func testReplaceWithPassageWritesBackOrLeavesTheTextAlone() {
        let selection = NSPasteboard(name: .init(UUID().uuidString)), clipboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { selection.releaseGlobally(); clipboard.releaseGlobally() }
        selection.clearContents()
        selection.setString("Example 1:4", forType: .string)
        var error: NSString?
        provider(clipboard: clipboard).replaceWithPassage(selection, userData: nil, error: &error)
        XCTAssertNil(error)
        XCTAssertEqual(selection.string(forType: .string), "Example 1:4 (NASB95)\n⁴ Grace and gracious words.")
        XCTAssertNil(clipboard.string(forType: .string), "the clipboard isn't touched")
        // A verse the source is missing is said, not filled.
        selection.clearContents()
        selection.setString("Example 1:3", forType: .string)
        provider(clipboard: clipboard).replaceWithPassage(selection, userData: nil, error: &error)
        XCTAssertEqual(selection.string(forType: .string), "Example 1:3 (NASB95)\n[verse 3 is missing in the NASB95 source]")
        // A reference past the chapter: an error, the text as it was.
        selection.clearContents()
        selection.setString("Example 1:9", forType: .string)
        provider(clipboard: clipboard).replaceWithPassage(selection, userData: nil, error: &error)
        XCTAssertEqual(error as String?, "Example 1 has 4 verses.")
        XCTAssertEqual(selection.string(forType: .string), "Example 1:9")
    }

    @MainActor
    func testOpenPassageOpensTheFirstReference() {
        let selection = NSPasteboard(name: .init(UUID().uuidString)), clipboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { selection.releaseGlobally(); clipboard.releaseGlobally() }
        selection.clearContents()
        selection.setString("as Example 2:2 says, and Example 1:1", forType: .string)
        var opened: [PassageRef] = []
        var error: NSString?
        provider(clipboard: clipboard, opened: { opened.append($0) }).openPassage(selection, userData: nil, error: &error)
        XCTAssertNil(error)
        XCTAssertEqual(opened.map(\.formatted), ["Example 2:2"])
        selection.clearContents()
        provider(clipboard: clipboard, opened: { opened.append($0) }).openPassage(selection, userData: nil, error: &error)
        XCTAssertNotNil(error)
        XCTAssertEqual(opened.count, 1)
    }
    #endif
}
