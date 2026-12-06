import SwiftData
import XCTest

/// Verses a note names in its words (2026-10-05): pasted from the reader with Add to note (or Copy
/// selection), or typed. The note shows at them, and they link to the note's own verses.
@MainActor
final class NoteMentionsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    /// Example 1 and Example 2, synthetic text as everywhere in the tests.
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2")
            .replacingOccurrences(of: "# Example 1", with: "# Example 2").replacingOccurrences(of: "Example 1:", with: "Example 2:")
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    let books = [(name: "Example", chapters: 2)]

    func testTheVersesANoteNames() {
        let body = """
        Grace, and more grace.

        Another phrase of grace.
        Example 2:2 (NASB95)

        See Example 1:2 and Example 2:1–2; Example 1:1, and again Ex 2:2.
        """
        let own = Daily.Passage(book: "Example", chapter: 1, start: 1, end: 1)
        let found = NoteMentions.passages(in: body, books: books, own: own)
        XCTAssertEqual(found.map(\.label), ["Example 2:2", "Example 1:2", "Example 2:1–2"], "its own verse left out, each once")
        XCTAssertEqual(NoteMentions.passages(in: "Nothing named here, 3:16 alone isn't a passage.", books: books), [])
    }

    func testPastedWordsCarryTheirReference() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 2))
        let anchor = try StudyActions.anchor(in: chapter, start: 4, end: 4)
        XCTAssertEqual(NoteMentions.quoted(anchor), anchor.quote + "\nExample 2:4 (NASB95)")
        XCTAssertEqual(NoteMentions.appending(anchor, to: "Grace first\n\n  "), "Grace first\n\n" + NoteMentions.quoted(anchor))
        XCTAssertEqual(NoteMentions.appending(anchor, to: ""), NoteMentions.quoted(anchor))
    }

    /// The reader's Copy (the iPad's edit menu, ⌘C) gives the words with their verse numbers and
    /// reference (ScriptureCopy), so they link the note they're pasted into; with nothing quotable
    /// selected, the text view copies as usual.
    func testCopyGivesTheWordsWithTheirReference() throws {
        let model = makeModel()
        XCTAssertNil(model.selectionCopy()?.plain)
        XCTAssertFalse(model.copySelection())
        model.location = .init(book: "Example", chapter: 2)
        model.selection = .init(start: 4, end: 4)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 4, end: 4)
        XCTAssertEqual(model.selectionCopy()?.plain, "⁴ " + anchor.quote + "\nExample 2:4 (NASB95)")
        XCTAssertEqual(NoteMentions.passages(in: try XCTUnwrap(model.selectionCopy()?.plain), books: books).map(\.label), ["Example 2:4"])
        // Words from mid-verse have no number before them.
        model.selection = .init(start: 4, end: 4, startOffset: 10, endOffset: 25)
        XCTAssertEqual(model.selectionCopy()?.plain, "gracious words.\nExample 2:4 (NASB95)")
    }

    /// Share quote… (lane plain-quote) sends a plain quote: the words selected, then their reference
    /// and edition, as Add to note puts them in a note; no verse numbers, footnotes or headings,
    /// which Copy keeps (decision 65).
    func testShareSendsAPlainQuote() throws {
        let model = makeModel()
        XCTAssertNil(model.plainQuote())
        model.selection = .init(start: 1, end: 2)
        let anchor = try XCTUnwrap(model.selectedAnchor())
        XCTAssertEqual(model.plainQuote(), NoteMentions.quoted(anchor))
        XCTAssertEqual(model.plainQuote(), """
            First phrase, with “punctuation” and <script>literal</script>.
            Another phrase of grace.
            Example 1:1–2 (NASB95)
            """)
        XCTAssertTrue(try XCTUnwrap(model.selectionCopy()?.plain).hasPrefix("¹ "), "Copy keeps its verse numbers")
        // Words from mid-verse are the words selected.
        model.location = .init(book: "Example", chapter: 2)
        model.selection = .init(start: 4, end: 4, startOffset: 10, endOffset: 25)
        XCTAssertEqual(model.plainQuote(), "gracious words.\nExample 2:4 (NASB95)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    /// Writing on Example 1:1, then going to Example 2 and adding verse 4: the note is saved with
    /// the words and their reference, and from then on it shows at 2:4 and links the two passages.
    func testAddToNoteShowsTheNoteAtThoseVersesFromThenOn() throws {
        let model = makeModel()
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        model.editorText = "Grace first"
        model.save()
        let uid = try XCTUnwrap(model.editing?.noteUID)

        model.location = .init(book: "Example", chapter: 2)
        model.selection = .init(start: 4, end: 4)
        model.addSelectionToNote()
        let note = try XCTUnwrap(model.actions.note(uid))
        let body = try XCTUnwrap(model.actions.current(note)?.body)
        XCTAssertTrue(body.hasPrefix("Grace first\n\n"))
        XCTAssertTrue(body.hasSuffix("\nExample 2:4 (NASB95)"), body)
        XCTAssertEqual(model.editing?.body, model.editing?.original, "saved at once")
        XCTAssertEqual(model.message, "Added Example 2:4 to the note, which shows there now")

        // In Example 2: listed, marked with the pen, in verse 4's notes, and linked back to 1:1.
        XCTAssertEqual(model.notesMentioningChapter().map(\.note.uid), [uid])
        XCTAssertEqual(model.notesMentioningChapter().first?.passages.map(\.label), ["Example 2:4"])
        XCTAssertEqual(model.mentionedVersesInChapter(), [4: 1])
        XCTAssertEqual(model.notesMentioning(verse: 4).map(\.uid), [uid])
        XCTAssertEqual(model.notesMentioning(verse: 2).map(\.uid), [])
        XCTAssertEqual(model.mentionLinks().map { "\($0.here.label) → \($0.there.label)" }, ["Example 2:4 → Example 1:1"])

        // In Example 1, where the note is: the link the other way, and no second listing.
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertEqual(model.mentionLinks().map { "\($0.here.label) → \($0.there.label)" }, ["Example 1:1 → Example 2:4"])
        XCTAssertEqual(model.notesMentioningChapter().count, 0)

        // All notes finds it by the verse it names, and says so; by its own verse it's simply there.
        model.filter.query = "Example 2:4"
        XCTAssertEqual(model.allNotes().map(\.uid), [uid])
        XCTAssertEqual(model.namedBySearch(note).map(\.label), ["Example 2:4"])
        model.filter.query = "Example 1:1"
        XCTAssertEqual(model.allNotes().map(\.uid), [uid])
        XCTAssertEqual(model.namedBySearch(note), [])
        model.filter.query = "Example 2:3"
        XCTAssertEqual(model.allNotes().map(\.uid), [])
        model.filter.query = ""

        // Taking the reference out of the words takes the link away.
        model.editorText = "Grace first"
        model.save()
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertEqual(model.notesMentioningChapter().count, 0)
        XCTAssertEqual(model.mentionedVersesInChapter(), [:])
    }

    /// A note in the Trash names nothing; a draft from Claude being edited waits for Save.
    func testTrashAndDraftsWait() throws {
        let model = makeModel()
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        model.editorText = "See Example 2:2"
        model.save()
        let uid = try XCTUnwrap(model.editing?.noteUID)
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        try model.actions.trash(XCTUnwrap(model.actions.note(uid)))
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [:])

        model.location = .init(book: "Example", chapter: 1)
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)))
        var e = try XCTUnwrap(model.editing)
        e.draftUID = "draft-being-edited"
        model.editing = e
        model.location = .init(book: "Example", chapter: 2)
        model.selection = .init(start: 1, end: 1)
        model.addSelectionToNote()
        XCTAssertNil(model.editing?.noteUID, "not saved")
        XCTAssertTrue(model.editing?.body.hasSuffix("Example 2:1 (NASB95)") ?? false)
        XCTAssertEqual(model.message, "Added Example 2:1. Save the note to keep it.")
    }
}
