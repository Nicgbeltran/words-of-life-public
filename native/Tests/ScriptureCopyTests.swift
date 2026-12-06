import AppKit
import SwiftData
import XCTest

/// Copying verses keeps everything the reader shows in them (the author, 2026-10-07): verse numbers,
/// NASB's footnote letters and their notes, italics, headings and the reference.
@MainActor
final class ScriptureCopyTests: XCTestCase {
    // Made-up verses, with NASB-style extras placed as nasb95-notes.sqlite3 places them.
    let chapter = Library.Chapter(book: "Example", chapter: 3, sha256: "made-up", verses: [
        .init(number: 1, text: "In the beginning was the Word, and the Word was God.", missing: false),
        .init(number: 2, text: "He was in the beginning with God. And He came.", missing: false),
        .init(number: 3, text: "All things came into being through Him.", missing: false),
    ])
    let nasb = NasbChapter(
        verses: [
            1: NasbVerse(italics: [17..<20], notes: [NasbNote(offset: 0, letter: "a", text: "Or *Logos*")]),
            // Two italic runs side by side ("into" and "being") make one.
            3: NasbVerse(italics: [16..<20, 20..<26], notes: [NasbNote(offset: 39, letter: "b", text: "Lit *by* Him")]),
        ],
        headings: [
            NasbHeading(verse: 1, at: 0, kind: .section, text: "The Word"),
            NasbHeading(verse: 1, at: 0, kind: .title, text: "A Psalm of David.", notes: [NasbNote(offset: 2, letter: "c", text: "2 Sam 15:13")]),
            // A section NASB begins mid-verse, as at Genesis 35:22.
            NasbHeading(verse: 2, at: 34, kind: .section, text: "He Came"),
        ])

    func passage(_ start: Int, _ end: Int, from: Int? = nil, to: Int? = nil, notes: Bool = true, headings: Bool = true,
                 nasb: NasbChapter?? = .none) throws -> ScriptureCopy.Passage {
        let anchor = try StudyActions.anchor(in: chapter, start: start, end: end, startOffset: from, endOffset: to)
        return try XCTUnwrap(ScriptureCopy.passage(anchor, in: chapter, nasb: nasb ?? self.nasb, notes: notes, headings: headings))
    }

    func testWholeVersesCarryNumbersLettersHeadingsAndFootnotes() throws {
        let p = try passage(1, 3)
        XCTAssertEqual(ScriptureCopy.text(p, markup: false), """
            The Word
            A ᶜPsalm of David.
            ¹ ᵃIn the beginning was the Word, and the Word was God.
            ² He was in the beginning with God.
            He Came
            And He came.
            ³ All things came into being through Him.ᵇ
            Example 3:1–3 (NASB95)

            ᶜ Title 2 Sam 15:13
            ᵃ 3:1 Or Logos
            ᵇ 3:3 Lit by Him
            """)
        // A note keeps NASB's italics (the words the translators supplied) and the bold heading.
        XCTAssertEqual(ScriptureCopy.text(p, markup: true), """
            **The Word**
            A ᶜPsalm of David.
            ¹ ᵃIn the beginning *was* the Word, and the Word was God.
            ² He was in the beginning with God.
            **He Came**
            And He came.
            ³ All things came *into being* through Him.ᵇ
            Example 3:1–3 (NASB95)

            ᶜ Title 2 Sam 15:13
            ᵃ 3:1 Or *Logos*
            ᵇ 3:3 Lit *by* Him
            """)
    }

    /// The reference still links a note the verses are pasted into, and nothing else does: the raised
    /// numbers aren't digits, and a footnote's "3:1" names no book.
    func testOnlyTheReferenceLinksANote() throws {
        let books = [(name: "Example", chapters: 3)]
        for markup in [false, true] {
            let text = ScriptureCopy.text(try passage(1, 3), markup: markup)
            XCTAssertEqual(NoteMentions.passages(in: text, books: books).map(\.label), ["Example 3:1–3"])
        }
    }

    func testWordsFromMidVerseLeaveOutWhatsOutsideThem() throws {
        // "was the Word…" to "…with God.": no number for verse 1, no letter before its first word,
        // no heading after "God.", and so no footnotes.
        let p = try passage(1, 2, from: 17, to: 33)
        XCTAssertEqual(ScriptureCopy.text(p, markup: true), """
            *was* the Word, and the Word was God.
            ² He was in the beginning with God.
            Example 3:1–2 (NASB95)
            """)
        // From the mid-verse heading's place: the heading comes with the words under it.
        XCTAssertEqual(ScriptureCopy.text(try passage(2, 2, from: 34), markup: false), "He Came\nAnd He came.\nExample 3:2 (NASB95)")
        // A letter at the verse's end comes only with its last word.
        XCTAssertEqual(ScriptureCopy.text(try passage(3, 3, to: 38), markup: false), "³ All things came into being through Him\nExample 3:3 (NASB95)")
        XCTAssertEqual(try passage(3, 3).footnotes.map(\.letter), ["b"])
    }

    /// As on the page: with footnotes off there are no letters or italics (a psalm's title stays),
    /// with headings off no headings; a chapter with no NASB extras has numbers and reference only.
    func testReaderOptionsDecideWhatComes() throws {
        XCTAssertEqual(ScriptureCopy.text(try passage(1, 3, notes: false, headings: false), markup: true), """
            A Psalm of David.
            ¹ In the beginning was the Word, and the Word was God.
            ² He was in the beginning with God. And He came.
            ³ All things came into being through Him.
            Example 3:1–3 (NASB95)
            """)
        XCTAssertEqual(ScriptureCopy.text(try passage(1, 2, nasb: .some(nil)), markup: true), """
            ¹ In the beginning was the Word, and the Word was God.
            ² He was in the beginning with God. And He came.
            Example 3:1–2 (NASB95)
            """)
        // A book's words aren't verses.
        var book = try StudyActions.anchor(in: chapter, start: 1, end: 1)
        book.resource = "book:example"
        XCTAssertNil(ScriptureCopy.passage(book, in: chapter, nasb: nasb, notes: true, headings: true))
    }

    func testRaisedCharacters() {
        XCTAssertEqual(ScriptureCopy.superscript("16"), "¹⁶")
        XCTAssertEqual(ScriptureCopy.superscript("abcdefghijklmnopqr"), "ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖᑫʳ")
        XCTAssertEqual(ScriptureCopy.emphasized(" supplied "), " *supplied* ")
        XCTAssertEqual(ScriptureCopy.emphasized("  "), "  ")
    }

    func testRichTextAndHTMLRaiseNumbersAndLettersAndKeepItalics() throws {
        let p = try passage(1, 3)
        let html = ScriptureCopy.html(p)
        XCTAssertTrue(html.contains("<sup><b>1</b></sup>&nbsp;<sup>a</sup>In the beginning <i>was</i> the Word"), html)
        XCTAssertTrue(html.contains("<b>He Came</b>"))
        XCTAssertTrue(html.contains("came <i>into being</i> through Him.<sup>b</sup></p>"))
        XCTAssertTrue(html.contains("<sup>a</sup> 3:1 Or <i>Logos</i>"))
        XCTAssertTrue(html.contains("Example 3:1–3 (NASB95)"))
        XCTAssertEqual(ScriptureCopy.escaped("<script>&\""), "&lt;script&gt;&amp;&quot;")

        let rich = ScriptureCopy.attributed(p)
        let text = rich.string as NSString
        XCTAssertTrue(rich.string.hasPrefix("The Word\nA cPsalm of David.\n1\u{00a0}aIn the beginning was the Word"), rich.string)
        XCTAssertFalse(rich.string.hasSuffix("\n"))
        func attributes(of words: String, after: Int = 0) -> [NSAttributedString.Key: Any] {
            let r = text.range(of: words, range: NSRange(location: after, length: text.length - after))
            return rich.attributes(at: r.location, effectiveRange: nil)
        }
        let verse = text.range(of: "1\u{00a0}").location
        XCTAssertGreaterThan(attributes(of: "1", after: verse)[.baselineOffset] as? CGFloat ?? 0, 0, "the verse number raised")
        XCTAssertGreaterThan(attributes(of: "aIn", after: verse)[.baselineOffset] as? CGFloat ?? 0, 0, "the letter raised")
        let italic = attributes(of: "was the", after: verse)[.font] as? NSFont
        XCTAssertTrue(italic?.fontDescriptor.symbolicTraits.contains(.italic) == true)
        let roman = attributes(of: "the Word", after: verse)[.font] as? NSFont
        XCTAssertFalse(roman?.fontDescriptor.symbolicTraits.contains(.italic) == true)

        let copied = ScriptureCopy.copied(p)
        XCTAssertEqual(copied.plain, ScriptureCopy.text(p, markup: false))
        XCTAssertEqual(copied.markup, ScriptureCopy.text(p, markup: true))
        let rtf = try XCTUnwrap(copied.rtf)
        let read = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        XCTAssertEqual(read.string, rich.string)
    }

    /// The model's Copy and a peek's Copy give the same; Add to note still adds the words alone.
    func testTheModelCopiesWithEverything() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
        model.selection = .init(start: 1, end: 2)
        let copied = try XCTUnwrap(model.selectionCopy())
        XCTAssertEqual(copied.plain, """
            ¹ First phrase, with “punctuation” and <script>literal</script>.
            ² Another phrase of grace.
            Example 1:1–2 (NASB95)
            """)
        XCTAssertNotNil(copied.rtf)
        XCTAssertTrue(copied.html?.contains("&lt;script&gt;literal&lt;/script&gt;") == true)
        XCTAssertEqual(model.passageCopy(.init(book: "Example", chapter: 1, start: 1, end: 2)), copied)
        XCTAssertEqual(model.quote(for: .init(start: 1, end: 2)), copied)
        // Verse 3 is missing in the source: nothing rather than a copy with a gap.
        XCTAssertNil(model.passageCopy(.init(book: "Example", chapter: 1, start: 2, end: 4)))
    }

    /// A note takes the copy's markup (NASB's italics as `*…*`) where it's pasted, in place of the
    /// selection; with no markup on the pasteboard it pastes as any text view does.
    func testTheNoteEditorPastesTheMarkup() throws {
        let board = NSPasteboard(name: .init("WordsOfLifeTests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertNil(CopiedText.markup(on: board))
        CopiedText(plain: "¹ In the beginning was\nExample 3:1 (NASB95)", markup: "¹ In the beginning *was*\nExample 3:1 (NASB95)").write(to: board)
        XCTAssertEqual(board.string(forType: .string), "¹ In the beginning was\nExample 3:1 (NASB95)")
        let view = LiveTextView(usingTextLayoutManager: false)
        view.isRichText = false
        view.pasteboard = board
        view.string = "Before REPLACE after"
        view.setSelectedRange(NSRange(location: 7, length: 7))
        view.paste(nil)
        XCTAssertEqual(view.string, "Before ¹ In the beginning *was*\nExample 3:1 (NASB95) after")
    }
}
