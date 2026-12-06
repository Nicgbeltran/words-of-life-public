import SwiftData
import XCTest

/// Books read as Logos opens them (Reading.swift, BookSession.swift): pages of paragraphs anchored
/// like verses, notes and highlights on them kept apart from Scripture's, following the Bible. The
/// classic book is BooksTests' made-up one; the rest is made up here.
@MainActor
final class ReadingTests: XCTestCase {
    var fixture: BooksTests!
    var shelf: ReadingShelf!
    var empty: URL!
    let book = Reading.BookID(kind: .classic, id: "made-up")

    override func setUp() async throws {
        fixture = BooksTests()
        try fixture.setUpWithError()
        empty = FileManager.default.temporaryDirectory.appending(path: "wol-reading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        shelf = ReadingShelf(classic: fixture.books, vault: VaultData(folder: empty), library: OpenLibrary(folder: empty))
        shelf.bible = [("Example", 1), ("John", 21), ("Romans", 16)]
        Reading.Names.shared.shelf = shelf
        Reading.Names.shared.forget()
    }

    override func tearDown() async throws {
        try fixture.tearDownWithError()
        try? FileManager.default.removeItem(at: empty)
    }

    func page(_ number: Int) throws -> Reading.Page {
        try XCTUnwrap(shelf.page(Reading.PageID(book: book, key: "made-up", number: number)))
    }

    func testAClassicSectionIsAPageOfParagraphs() throws {
        XCTAssertEqual(shelf.firstPage(book)?.number, 2, "Book One has no words of its own: the book opens at Chapter 1")
        let chapter = try page(2)
        XCTAssertEqual(chapter.title, "Chapter 1")
        XCTAssertEqual(chapter.path, ["Book One"])
        XCTAssertEqual(chapter.paragraphs.map(\.text), ["The made-up mortification of sin, Rom. 8:13."])
        XCTAssertEqual(chapter.paragraphs[0].italics, [NSRange(location: 12, length: 13)])
        XCTAssertEqual(chapter.paragraphs[0].refs.map(\.passage.formatted), ["Romans 8:13"])
        XCTAssertEqual(chapter.paragraphs[0].block, 1, "the heading repeating the title isn't shown; the paragraph keeps its block")
        XCTAssertNil(chapter.previous)
        XCTAssertEqual(chapter.next?.number, 3)
        // A part with no words: its parts to choose from.
        let part = try page(1)
        XCTAssertTrue(part.paragraphs.isEmpty)
        XCTAssertEqual(part.parts.map(\.title), ["Chapter 1", "Chapter 2"])
        XCTAssertEqual(shelf.contents(book, under: nil).map(\.title), ["Book One", "Book Two"])
        XCTAssertEqual(shelf.pageTitle(Reading.PageID(book: book, key: "made-up", number: 3)), "Chapter 2")
        // Following the Bible: the section citing Romans 8:28 most closely, at the paragraph citing it.
        let found = try XCTUnwrap(shelf.page(in: book, for: PassageRef(book: "Romans", chapter: 8, verse: 28)))
        XCTAssertEqual(found.page.number, 3)
        XCTAssertEqual(found.paragraph, 2)
        XCTAssertNil(shelf.page(in: book, for: PassageRef(book: "John", chapter: 3, verse: 16)))
    }

    func testNotesAndHighlightsOnABookAreAnchoredLikeVersesAndKeptApart() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let chapter = try page(2)
        let anchor = try StudyActions.anchor(in: chapter.asChapter, start: 1, end: 1, startOffset: 12, endOffset: 25, resource: book.resource)
        XCTAssertEqual(anchor.quote, "mortification")
        XCTAssertFalse(anchor.isScripture)
        XCTAssertEqual(anchor.reference, "A Made-up Treatise · Chapter 1 ¶1")
        XCTAssertEqual(Reading.PageID(anchor: anchor), chapter.id)
        XCTAssertEqual(NoteMentions.quoted(anchor), "mortification\nA Made-up Treatise · Chapter 1 ¶1", "no NASB95 after a book's words")
        let note = try actions.newNote(anchor, body: "On mortification")
        try actions.highlight(anchor, color: "gold")
        XCTAssertEqual(actions.marks(on: anchor).count, 1)
        var onScripture = anchor
        onScripture.resource = "NASB95"
        XCTAssertTrue(actions.marks(on: onScripture).isEmpty, "a Bible book of the same name and number knows nothing of it")

        // The archive keeps them out of the web app's sections (its restore checks every anchor
        // against NASB95), and this app's import brings them back, with no Scripture needed.
        container.mainContext.insert(ReadingPlace(uid: book.resource, key: "made-up", number: 2, paragraph: 1, title: "Chapter 1"))
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertEqual((archive["notes"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual((archive["highlights"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual((archive["revisions"] as? [[String: Any]])?.count, 0)
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertEqual((books["notes"] as? [[String: Any]])?.first?["id"] as? String, note.uid)
        XCTAssertEqual((books["notes"] as? [[String: Any]])?.first?["resource"] as? String, "book:made-up")
        XCTAssertEqual((books["highlights"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((books["revisions"] as? [[String: Any]])?.count, 1)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(StudyExport.data(container.mainContext), context: other.mainContext, library: Library.inMemory())
        XCTAssertEqual([report.notes, report.highlights, report.revisions], [1, 1, 1], report.problems.joined(separator: "; "))
        let back = try XCTUnwrap(StudyActions(context: other.mainContext).note(note.uid))
        XCTAssertEqual(back.anchor, anchor)
        XCTAssertEqual(StudyActions(context: other.mainContext).current(back)?.body, "On mortification")
        XCTAssertEqual(StudyActions(context: other.mainContext).fetch(ReadingPlace.self).map { "\($0.uid) \($0.title)" }, ["book:made-up Chapter 1"],
                       "where he was in the book comes back with a backup")
    }

    func testANoteFindsItsWordsAgainWhenTheBookChanges() throws {
        let paragraphs = [Reading.Paragraph(kind: .text, text: "First words here."), Reading.Paragraph(kind: .text, text: "Grace abounding to the chief.")]
        var shown = Reading.Page(id: Reading.PageID(book: book, key: "x", number: 1), bookTitle: "B", author: "", title: "T", path: [],
                                 paragraphs: paragraphs, previous: nil, next: nil, credit: "", sha256: Reading.hash(paragraphs))
        let anchor = try StudyActions.anchor(in: shown.asChapter, start: 2, end: 2, startOffset: 6, endOffset: 15, resource: book.resource)
        XCTAssertEqual(anchor.quote, "abounding")
        XCTAssertEqual(Reading.locate(anchor, in: shown), anchor)
        // A rebuild puts a heading before it.
        shown.paragraphs = [Reading.Paragraph(kind: .heading(2), text: "A new heading")] + paragraphs
        shown.sha256 = Reading.hash(shown.paragraphs)
        let moved = try XCTUnwrap(Reading.locate(anchor, in: shown))
        XCTAssertEqual([moved.start, moved.end, moved.startOffset, moved.endOffset], [3, 3, 6, 15])
        XCTAssertEqual(moved.sourceHash, shown.sha256)
        // Words across two paragraphs come back across the same two.
        let across = try StudyActions.anchor(in: shown.asChapter, start: 2, end: 3, startOffset: 6, endOffset: 5, resource: book.resource)
        shown.paragraphs.removeFirst()
        shown.sha256 = Reading.hash(shown.paragraphs)
        let found = try XCTUnwrap(Reading.locate(across, in: shown))
        XCTAssertEqual([found.start, found.end, found.startOffset, found.endOffset], [1, 2, 6, 5])
        // Words that are gone are nowhere, rather than on other words.
        shown.paragraphs = [Reading.Paragraph(kind: .text, text: "Nothing like it.")]
        shown.sha256 = Reading.hash(shown.paragraphs)
        XCTAssertNil(Reading.locate(anchor, in: shown))
    }

    func testMarkdownInYourOwnBooks() {
        let p = Reading.inline("Read **this** and *that*, see [[Romans 08#^v28|Romans 8:28]] and Jn 3:16.", books: shelf.bible)
        XCTAssertEqual(p.text, "Read this and that, see Romans 8:28 and Jn 3:16.")
        XCTAssertEqual(p.bold, [NSRange(location: 5, length: 4)])
        XCTAssertEqual(p.italics, [NSRange(location: 14, length: 4)])
        XCTAssertEqual(p.refs.map(\.passage.formatted), ["Romans 8:28", "John 3:16"])
        XCTAssertEqual((p.text as NSString).substring(with: p.refs[1].range), "Jn 3:16")
        XCTAssertEqual(Reading.inline("snake_case_words stay", books: shelf.bible).text, "snake_case_words stay")
    }

    func testOldStyleReferencesInTheClassics() {
        let bible: [(name: String, chapters: Int)] = [("Psalms", 150), ("Zechariah", 14), ("Matthew", 28), ("John", 21), ("Romans", 16), ("1 Corinthians", 16)]
        func links(_ text: String) -> [String] {
            Reading.links(in: text, books: bible).map { (text as NSString).substring(with: $0.range) + " → " + $0.passage.formatted }
        }
        XCTAssertEqual(links("a fountain opened (Zech. xiii. 1), and"), ["Zech. xiii. 1 → Zechariah 13:1"])
        XCTAssertEqual(links("Homily XV. Matt. V. 1, 2."), ["Matt. V. 1 → Matthew 5:1", "2 → Matthew 5:2"])
        XCTAssertEqual(links("as 1 Cor. xv. 22, 45 shows"), ["1 Cor. xv. 22 → 1 Corinthians 15:22", "45 → 1 Corinthians 15:45"])
        XCTAssertEqual(links("I Cor. xv. 22"), ["I Cor. xv. 22 → 1 Corinthians 15:22"])
        XCTAssertEqual(links("the long psalm (Ps. cxix. 105-112)"), ["Ps. cxix. 105-112 → Psalms 119:105–112"])
        XCTAssertEqual(links("See John 1. 32-34 and Rom. viii. 28."), ["John 1. 32-34 → John 1:32–34", "Rom. viii. 28 → Romans 8:28"])
        XCTAssertEqual(links("Rom 8:28; 9:4"), ["Rom 8:28 → Romans 8:28", "9:4 → Romans 9:4"], "the modern form as before")
        // Not references: a psalm list with commas, a chapter a book hasn't, a word that only looks Roman.
        XCTAssertEqual(links("Psalm 23, 24 and 25 were sung"), [])
        XCTAssertEqual(links("Zech. xx. 1"), [])
        XCTAssertEqual(links("Mark civil. 3"), [])
        XCTAssertEqual([Reading.roman("xiii"), Reading.roman("cxix"), Reading.roman("XV"), Reading.roman("iiii"), Reading.roman("vx")], [13, 119, 15, nil, nil])
    }

    func testWhatPrintLeftInAConvertedBook() {
        let tidy = ReadingShelf.tidy([
            .init(kind: .text, text: "C h a p t e r"),
            .init(kind: .text, text: "T"), .init(kind: .text, text: "he ultimate ground."),
            .init(kind: .text, text: "G OD ’ S S OVEREIGNTY: T HE F OUNDATION “Our God is in the heavens”"),
            .init(kind: .text, text: "CHAPTER 5."),
            .init(kind: .text, text: "I AM is a name, and A is a letter."),
        ])
        XCTAssertEqual(tidy.map(\.text), ["Chapter", "The ultimate ground.", "GOD’S SOVEREIGNTY: THE FOUNDATION", "“Our God is in the heavens”",
                                          "CHAPTER 5.", "I AM is a name, and A is a letter."])
        XCTAssertEqual(tidy.map(\.kind), [.heading(3), .text, .heading(3), .text, .heading(3), .text])
    }

    func testACommentaryPageFollowsItsVerses() {
        let one = PassageRef(book: "John", chapter: 2, verse: 1, endVerse: 2), three = PassageRef(book: "John", chapter: 2, verse: 3)
        let elsewhere = PassageRef(book: "John", chapter: 19, verse: 26)
        let entries = [Reading.Paragraph(kind: .label, text: "Verses 1–2", on: one), .init(kind: .text, text: "A", on: one),
                       .init(kind: .label, text: "Verse 3", on: three),
                       .init(kind: .text, text: "B, see Jn 19:26", refs: [Reading.Link(range: NSRange(location: 7, length: 8), passage: elsewhere)], on: three)]
        let commentary = Reading.Page(id: Reading.PageID(book: .init(kind: .commentary, id: "c"), key: "John", number: 2), bookTitle: "C",
                                      author: "C", title: "John 2", path: [], paragraphs: entries, previous: nil, next: nil, credit: "",
                                      sha256: Reading.hash(entries))
        XCTAssertEqual(commentary.paragraph(for: PassageRef(book: "John", chapter: 2, verse: 2)), 1)
        XCTAssertEqual(commentary.paragraph(for: PassageRef(book: "John", chapter: 2, verse: 3)), 3)
        XCTAssertEqual(commentary.passage(at: 4), three, "an entry leads the Bible to its verses, not to a reference in it")
        // Prose: the reference at the top, else the last one before it.
        let rom = PassageRef(book: "Romans", chapter: 8, verse: 28)
        let prose = [Reading.Paragraph(kind: .text, text: "Rom 8:28", refs: [Reading.Link(range: NSRange(location: 0, length: 8), passage: rom)]),
                     .init(kind: .text, text: "And so on.")]
        let essay = Reading.Page(id: Reading.PageID(book: book, key: "made-up", number: 9), bookTitle: "B", author: "", title: "T", path: [],
                                paragraphs: prose, previous: nil, next: nil, credit: "", sha256: Reading.hash(prose))
        XCTAssertEqual(essay.passage(at: 2), rom)
        XCTAssertEqual(essay.passage(at: 1), rom)
    }

    func testSearchingABook() throws {
        let found = shelf.search(book, "abounding")
        XCTAssertEqual(found.map(\.title), ["Chapter 2"])
        XCTAssertEqual(found.first?.page.number, 3)
        XCTAssertTrue(shelf.search(Reading.BookID(kind: .classic, id: "other"), "abounding").isEmpty, "within the one book only")
        XCTAssertEqual(ReadingShelf.terms("grace \"made up\" a"), ["made up", "grace"])
        XCTAssertEqual(ReadingShelf.around("One two three", "two", size: 6), "…e two …")
        // A result opens at the words, selected.
        let session = BookSession(book: book, page: try XCTUnwrap(shelf.firstPage(book)), shelf: shelf, linked: false)
        session.find("second", on: try XCTUnwrap(found.first?.page))
        XCTAssertEqual(session.pageID.number, 3)
        XCTAssertEqual(session.selectedAnchor()?.quote, "second")
        XCTAssertEqual(session.back.map(\.number), [2], "Back returns to where the search was made")
    }

    /// A sermon or chapter titled with its passage keeps a linked Bible there while it's read.
    func testAPageOnAPassage() {
        shelf.bible = [("Exodus", 40), ("Psalms", 150), ("John", 21), ("Romans", 16)]
        XCTAssertEqual(shelf.titlePassage("Exodus 1:1-14")?.formatted, "Exodus 1:1–14")
        XCTAssertEqual(shelf.titlePassage("Psalm 23")?.formatted, "Psalms 23")
        XCTAssertEqual(shelf.titlePassage("Message 4: Romans 8:28")?.formatted, "Romans 8:28")
        XCTAssertNil(shelf.titlePassage("Message 5: A Run-In with God"))
        XCTAssertNil(shelf.titlePassage("Grace abounding, as in Romans 8:28 and all through the letters"), "a passage in passing isn't the title's")
        let exodus = PassageRef(book: "Exodus", chapter: 1, verse: 1, endVerse: 14)
        let words = [Reading.Paragraph(kind: .text, text: "Joseph died (Gen 50:26).",
                                       refs: [Reading.Link(range: NSRange(location: 13, length: 9), passage: PassageRef(book: "Genesis", chapter: 50, verse: 26))]),
                     .init(kind: .text, text: "And the king said…")]
        let sermon = Reading.Page(id: Reading.PageID(book: .init(kind: .vault, id: "Example Chapel"), key: "x.md", number: 1), bookTitle: "H", author: "",
                                  title: "Exodus 1:1-14", path: [], paragraphs: words, previous: nil, next: nil, credit: "",
                                  sha256: Reading.hash(words), on: exodus)
        XCTAssertEqual(sermon.passage(at: 1), exodus, "the sermon's text, not Genesis quoted in passing")
        XCTAssertEqual(sermon.passage(at: 2), exodus)
        XCTAssertEqual(sermon.paragraph(for: PassageRef(book: "Exodus", chapter: 1, verse: 8)), 1)
    }

    func testNamesOfBooksAndPlaces() {
        XCTAssertEqual(Reading.BookID(resource: "vault:Desiring God (Piper)"), Reading.BookID(kind: .vault, id: "Desiring God (Piper)"))
        XCTAssertEqual(Reading.BookID(resource: "commentary:matthew-henry")?.kind, .commentary)
        XCTAssertNil(Reading.BookID(resource: "NASB95"))
        XCTAssertNil(Reading.BookID(resource: "paper:x"))
        let (title, author) = ReadingShelf.splitAuthor("Desiring God (Piper)", fallback: "")
        XCTAssertEqual([title, author], ["Desiring God", "Piper"])
        XCTAssertEqual(Reading.short("Chapter 5. - The Knowledge of God Conspicuous in the Creation", 34), "Chapter 5")
        XCTAssertEqual(Reading.short("1. The Happiness of God: Foundation for Christian Hedonism", 34), "1. The Happiness of God")
        XCTAssertEqual(Reading.short("Institutes of the Christian Religion", 30), "Institutes of the Christian R…")
    }

    /// The Bible's lists (the chapter's notes and highlights, the notes on a verse) leave out notes
    /// on a commentary's page for the same chapter; the place you're at in a book is kept once.
    func testTheBibleKeepsToScriptureAndAPlaceIsKeptOnce() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-reading-\(UUID().uuidString)")!,
                             keepsArchive: false, shelf: shelf)
        model.location = .init(book: "Example", chapter: 1)
        let verse = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        var onCommentary = verse
        onCommentary.resource = "commentary:c"
        try model.actions.newNote(verse, body: "On the verse")
        try model.actions.newNote(onCommentary, body: "On the commentary")
        try model.actions.highlight(onCommentary, color: "blue")
        model.changed()
        XCTAssertEqual(model.notesInChapter().map(\.resource), ["NASB95"])
        XCTAssertTrue(model.marksInChapter().isEmpty)
        XCTAssertEqual(model.notes(on: verse).count, 1)
        XCTAssertEqual(model.notes(on: onCommentary).count, 1)

        let id = Reading.PageID(book: book, key: "made-up", number: 2)
        model.rememberPlace(of: book, page: id, paragraph: 1, force: true)
        container.mainContext.insert(ReadingPlace(uid: book.resource, key: "made-up", number: 3, paragraph: 1, title: "an older copy"))
        model.rememberPlace(of: book, page: id, paragraph: 4, force: true)
        let places = model.actions.fetch(ReadingPlace.self)
        XCTAssertEqual(places.count, 1, "a copy from another device before they synced is one again")
        XCTAssertEqual([places[0].number, places[0].paragraph], [2, 4])
        XCTAssertEqual(places[0].title, "Chapter 1")
    }
}
