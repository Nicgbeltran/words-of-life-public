import SwiftData
import XCTest

/// Search, one entrance (lane search: W1-14, W1-67, W1-76, W1-45): the Bible's query read explicitly
/// (phrases with any quotes, OR, words left out, unsupported operators reported), a scope and pages
/// past the first 50 with each book's count, notes found when every word is in them, and Ask my notes'
/// failures in plain words. Made-up books and notes; no Bible text.
@MainActor
final class BibleSearchTests: XCTestCase {
    // MARK: Reading the query

    func testTheQueryIsReadExplicitly() {
        XCTAssertEqual(Library.query("grace faith").expression, "\"grace\" AND \"faith\"")
        XCTAssertEqual(Library.expression(for: "grace faith"), "\"grace\" AND \"faith\"")  // as before
        XCTAssertEqual(Library.query("“of grace”").expression, "\"of grace\"", "curly quotes are a phrase too")
        XCTAssertEqual(Library.query("\"of grace\" “gracious words”").expression, "\"of grace\" AND \"gracious words\"")
        XCTAssertEqual(Library.query("graci*").expression, "\"graci\"*")
        XCTAssertEqual(Library.query("grace OR faith").expression, "(\"grace\" OR \"faith\")")
        XCTAssertEqual(Library.query("grace OR faith words").expression, "(\"grace\" OR \"faith\") AND \"words\"")
        XCTAssertEqual(Library.query("grace -words").expression, "\"grace\" NOT \"words\"")
        XCTAssertEqual(Library.query("grace NOT words").expression, "\"grace\" NOT \"words\"")
        XCTAssertEqual(Library.query("grace or faith").expression, "(\"grace\" OR \"faith\")", "or between two words, as the Greek search reads it")
        XCTAssertEqual(Library.query("or").expression, "\"or\"", "alone, a word")
        XCTAssertEqual(Library.query("\"life or death\"").expression, "\"life or death\"", "in quotes, words")
        XCTAssertEqual(Library.query("grace AND NOT words").expression, "\"grace\" NOT \"words\"")
        XCTAssertEqual(Library.query("well-being").expression, "\"well-being\"", "a minus inside a word isn't an operator")
        XCTAssertNil(Library.query("grace faith").problem)
        // What isn't read is said, and never searched for as a word.
        let near = Library.query("grace NEAR faith")
        XCTAssertEqual(near.expression, "\"grace\" AND \"faith\"")
        XCTAssertNotNil(near.problem)
        XCTAssertTrue(near.problem?.contains("NEAR") ?? false, near.problem ?? "")
        let brackets = Library.query("(grace OR faith)")
        XCTAssertEqual(brackets.expression, "(\"grace\" OR \"faith\")")
        XCTAssertNotNil(brackets.problem)
        // Only words left out: nothing to look for.
        let only = Library.query("-grace")
        XCTAssertEqual(only.expression, "")
        XCTAssertNotNil(only.problem)
        // The words to light in a verse: what was looked for, not what was left out.
        let mixed = Library.query("grace OR “of faith” graci* -words")
        XCTAssertEqual(mixed.words, ["grace", "of", "faith", "graci*"])
        // As the notes list reads a search: phrases kept, prefix stars off, OR and left-out words flagged.
        XCTAssertEqual(mixed.notesQuery, "grace \"of faith\" graci")
        XCTAssertTrue(mixed.hasOr)
        XCTAssertTrue(mixed.hasLeftOut)
        XCTAssertEqual(Library.query("grace NEAR (faith)").notesQuery, "grace faith", "operators and brackets aren't note words")
        XCTAssertFalse(Library.query("\"life OR death\"").hasOr, "a capital OR in quotes is a word")
    }

    func testHighlightMarksBecomeRanges() {
        let marked = "\u{1}Grace\u{2} and \u{1}gracious\u{2} words"
        let plain = "Grace and gracious words" as NSString
        XCTAssertEqual(Library.marked(marked).map { plain.substring(with: $0) }, ["Grace", "gracious"])
        XCTAssertEqual(Library.marked("none"), [])
    }

    // MARK: Scope and pages

    /// Example (OT, from ModelTests) and a made-up New Testament book with 60 verses holding "grace".
    private func library() throws -> Library {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let lines = (1...61).map { n in "Sample 1:\(n) — \(n == 61 ? "Faith alone" : "Grace number \(n)"). ^v\(n)" }
        let sample = """
        ---
        book: "Sample"
        chapter: 1
        testament: NT
        book_order: 40
        verses: 61
        translation: NASB95
        type: scripture
        ---
        # Sample 1
        \(lines.joined(separator: "\n"))

        """
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(sample.utf8))))
        return library
    }

    func testAScopeAndPagesPastTheFirstFifty() throws {
        let library = try library()
        XCTAssertEqual(library.search("grace").total, 62)
        let first = library.search("grace")
        XCTAssertEqual(first.hits.count, 50)
        let next = library.search("grace", offset: 50)
        XCTAssertEqual(next.hits.count, 12, "the rest, past the first 50")
        XCTAssertTrue(Set(first.hits).isDisjoint(with: Set(next.hits)))
        XCTAssertEqual(library.search("grace", scope: .testament("NT")).total, 60)
        XCTAssertEqual(library.search("grace", scope: .testament("OT")).total, 2)
        XCTAssertEqual(library.search("grace", scope: .book("Example")).hits.map(\.verse), [2, 4])
        XCTAssertEqual(library.search("grace", scope: Library.Scope("nt")).total, 60, "the notes list's Book choice")
        XCTAssertEqual(Library.Scope("group:Gospels"), .books(NoteFilter.groups.first { $0.name == "Gospels" }?.books ?? []))
        XCTAssertEqual(Library.Scope(""), .all)
        XCTAssertEqual(Library.Scope("Romans"), .book("Romans"))
        // The words FTS5 matched, lit (its own highlight, so a prefix lights the whole word).
        let lit = try XCTUnwrap(library.search("graci*").hits.first)
        XCTAssertEqual(lit.lit.map { (lit.text as NSString).substring(with: $0) }, ["gracious"])
        let books = library.bookCounts("grace", scope: .all)
        XCTAssertEqual(books.map(\.book), ["Example", "Sample"])
        XCTAssertEqual(books.map(\.count), [2, 60])
        XCTAssertEqual(library.search("grace -number").total, 2)
        XCTAssertEqual(library.search("faith OR gracious").total, 2)
        XCTAssertEqual(library.search("-grace").total, 0)
    }

    // MARK: Your notes

    func testNotesAreFoundWhenEveryWordIsInThem() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!,
                             keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let older = try model.actions.newNote(try StudyActions.anchor(in: chapter, start: 2, end: 2), body: "Patience while waiting, a made-up thought.")
        let newer = try model.actions.newNote(try StudyActions.anchor(in: chapter, start: 4, end: 4), body: "More patience, waiting again.")
        _ = try model.actions.newNote(try StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Patience only.")
        model.changed()
        func filter(_ query: String, book: String = "") -> NoteFilter {
            var f = NoteFilter()
            f.query = query
            f.book = book
            f.view = "All"
            return f
        }
        let found = model.searchNotes(filter("patience waiting"), limit: 5)
        XCTAssertEqual(found.total, 2)
        XCTAssertEqual(found.hits.map(\.target), [.note(newer.uid), .note(older.uid)], "every word, the newest first")
        let phrase = model.searchNotes(filter("“patience while”"), limit: 5)
        XCTAssertEqual(phrase.hits.map(\.target), [.note(older.uid)], "a phrase stays a phrase")
        let thunder = model.searchNotes(filter("patience thunder"), limit: 5)
        XCTAssertEqual(thunder.total, 0)
        let nt = model.searchNotes(filter("patience", book: "nt"), limit: 5)
        XCTAssertEqual(nt.total, 0, "Example is in the Old Testament")
        let ot = model.searchNotes(filter("patience", book: "ot"), limit: 5)
        XCTAssertEqual(ot.total, 3)
        // What All notes would list for the same filter: the notes list's own matching.
        XCTAssertEqual(ot.total, model.notesMatching([filter("patience", book: "ot")])[0].count + model.highlightsMatching([filter("patience", book: "ot")])[0].count)
    }

    // MARK: Ask my notes

    func testAskMyNotesSaysWhyInPlainWords() {
        XCTAssertEqual(AskMyNotes.plainReason(LocalModelError.exceededContext),
                       "That question needs more of your notes than the model can read at once. Try a shorter question, or name a passage.")
        XCTAssertTrue(AskMyNotes.plainReason(LocalModelError.schemaMismatch(["x"])).hasPrefix("The model’s answer came back in a shape"))
        XCTAssertTrue(AskMyNotes.plainReason(LocalModelError.unreadable("raw")).hasPrefix("The model’s answer came back in a shape"))
        XCTAssertEqual(AskMyNotes.plainReason(LocalModelError.unavailable("Apple Intelligence is off")), "Apple Intelligence is off")
        XCTAssertTrue(AskMyNotes.plainReason(LocalModelError.stopped("x")).hasPrefix("The model stopped"))
        #if canImport(llama)
        XCTAssertTrue(AskMyNotes.plainReason(LlamaChatRunner.Failure.load("x")).contains("wouldn’t start"))
        XCTAssertFalse(AskMyNotes.plainReason(LlamaChatRunner.Failure.decode(-1)).contains("-1"))
        #endif
        XCTAssertFalse(AskMyNotes.plainReason(NSError(domain: "FoundationModels.LanguageModelSession.GenerationError", code: -1)).contains("Domain"))
    }
}
