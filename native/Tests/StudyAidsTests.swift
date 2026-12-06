import SQLite3
import SwiftData
import XCTest

/// The study aids from the newcomer walkthrough (docs/newcomer-walkthrough.md ideas 36–44),
/// against a small made-up library: none of it is any work's text.
final class StudyAidsTests: XCTestCase {
    var folder: URL!
    var library: OpenLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-aids-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE intros(source TEXT, book TEXT, text TEXT, PRIMARY KEY(source, book));
            CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT, PRIMARY KEY(source, book, chapter));
            CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
            CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
            CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
            INSERT INTO sources VALUES
              ('verse','commentary','Made-up Verse Notes','Verse','Public domain (1706); a made-up module',3,1),
              ('whole','commentary','Made-up Synopsis','Synopsis','Public domain (Made Up, 1857–1867)',1,2),
              ('early','commentary','Made-up Early Notes','Early','© 1997 Made Up Press',1,3),
              ('intro','commentary','Made-up Overviews','Overviews','Free to use',0,4),
              ('none','commentary','Made-up Nothing','Nothing','Public domain',0,5);
            INSERT INTO source_groups VALUES('verse','Whole Bible',1),('whole','Brethren',3),('early','Study notes',0),('intro','Study notes',0);
            INSERT INTO comments VALUES
              ('verse','Example',1,1,2,'Made-up note on verses one and two.'),
              ('verse','Example',1,3,3,'Made-up note on verse three: the made-up words "kept" here.'),
              ('verse','Example',1,3,4,'Made-up note on verses three and four.'),
              ('whole','Example',1,1,999,'Made-up synopsis of the whole chapter.'),
              ('early','Example',1,1,1,'Made-up note on verse one only.');
            INSERT INTO chapter_intros VALUES('intro','Example',1,'Made-up overview.'),('verse','Example',1,'Made-up overview too.');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        library = OpenLibrary(folder: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: 37 and 38: commentary choices say what each has here

    func testCoverageCountsTheVersesTheWholeChapterAndTheOverview() {
        let covered = library.coverage(book: "Example", chapter: 1, start: 3, end: 3)
        XCTAssertEqual(covered["verse"], .init(onVerses: 2, whole: 0, inChapter: 3, overview: true))
        XCTAssertEqual(covered["whole"], .init(onVerses: 0, whole: 1, inChapter: 1, overview: false), "a note on the whole chapter isn't one on the verse")
        XCTAssertEqual(covered["early"], .init(onVerses: 0, whole: 0, inChapter: 1, overview: false))
        XCTAssertEqual(covered["intro"], .init(overview: true))
        XCTAssertNil(covered["none"])
    }

    func testChoicesSayWhatEachHasInPlainWords() {
        let choices = library.sourceChoices(book: "Example", chapter: 1, start: 3, end: 3)
        func text(_ id: String) -> String? { choices.first { $0.id == id }?.reachText(chapter: "Example 1", verses: "1:3") }
        XCTAssertEqual(text("verse"), "2 notes on 1:3 + overview")
        XCTAssertEqual(text("whole"), "On Example 1 as a whole")
        XCTAssertEqual(text("early"), "1 note on Example 1, none on 1:3")
        XCTAssertEqual(text("intro"), "Overview of Example 1 only")
        XCTAssertEqual(text("none"), "Nothing on Example 1")
        // With no verse in view, the chapter's notes are what it has.
        let chapterOnly = library.sourceChoices(book: "Example", chapter: 1, start: nil, end: nil)
        XCTAssertEqual(chapterOnly.first { $0.id == "early" }?.reachText(chapter: "Example 1", verses: nil), "1 note on Example 1")
        XCTAssertEqual(chapterOnly.first { $0.id == "verse" }?.reach, .verses)
        // Title, group and era come from the library's own rows.
        let verse = choices.first { $0.id == "verse" }
        XCTAssertEqual([verse?.name, verse?.group, verse?.era], ["Made-up Verse Notes", "Whole Bible", "1706"])
        XCTAssertEqual(choices.first { $0.id == "whole" }?.era, "Made Up, 1857–1867")
        XCTAssertEqual(choices.first { $0.id == "early" }?.era, "1997")
        XCTAssertNil(choices.first { $0.id == "intro" }?.era)
        XCTAssertEqual(choices.first { $0.id == "none" }?.group, "Other")
    }

    func testChoicesKeepTheLibrarysGroupsAndFilter() {
        let choices = library.sourceChoices(book: "Example", chapter: 1, start: 3, end: 3)
        XCTAssertEqual(SourceChoice.ordered(choices).map(\.name), ["Study notes", "Whole Bible", "Brethren", "Other"])
        XCTAssertEqual(SourceChoice.ordered(choices).first?.items.map(\.id), ["early", "intro"])
        XCTAssertEqual(SourceChoice.filter(choices, scope: .verses, search: "").map(\.id), ["verse"])
        XCTAssertEqual(Set(SourceChoice.filter(choices, scope: .chapter, search: "").map(\.id)), ["verse", "whole", "early", "intro"])
        XCTAssertEqual(SourceChoice.filter(choices, scope: .all, search: "").count, 5)
        XCTAssertEqual(SourceChoice.filter(choices, scope: .all, search: "brethren").map(\.id), ["whole"])
        XCTAssertEqual(SourceChoice.filter(choices, scope: .all, search: "1706 verse").map(\.id), ["verse"])
    }

    func testTheTabsChoicesSayWhenOnlyAnEarlierNoteIsThere() {
        let commentaries = library.commentaries(book: "Example", chapter: 1, start: 3, end: 3)
        let choices = SourceChoice.forVerses(commentaries, groups: library.commentaryGroups)
        func text(_ id: String) -> String? { choices.first { $0.id == id }?.reachText(chapter: "Example 1", verses: "1:3") }
        XCTAssertEqual(text("verse"), "2 notes on 1:3 + overview")
        XCTAssertEqual(text("whole"), "On Example 1 as a whole")
        XCTAssertEqual(text("early"), "Nearest note before 1:3: verse 1")
        XCTAssertEqual(text("intro"), "Overview of Example 1 only")
        XCTAssertNil(text("none"), "the tab lists only works with something here")
    }

    // MARK: 40: selected English words beside the original words

    func word(_ position: Int, _ original: String, _ gloss: String, _ strong: String, verse: Int = 1) -> ReferenceData.Word {
        .init(verse: verse, position: position, language: "G", original: original, translit: original, gloss: gloss,
              strong: strong, grammar: "N-NSN", lemma: original, lexicalGloss: gloss)
    }

    func testSelectedWordsMeetTheOriginalWordsByTheirRenderings() {
        let words = [word(1, "ouden", "No", "G3762"), word(2, "ara", "therefore", "G0686"), word(3, "krima", "verdict", "G2631"),
                     word(4, "tois", "to those", "G3588"), word(5, "agapao", "loving", "G0025")]
        let bsb: [Int: [String: [String]]] = [1: ["G3762": ["no"], "G2631": ["condemnation"], "G0025": ["love"]]]
        let found = WordMatch.match(selected: "there is now no condemnation for those who loved", words: words, bsb: bsb)
        XCTAssertEqual(found.matches.map(\.id), ["1.1", "1.3", "1.4", "1.5"])
        XCTAssertEqual(found.matches.first { $0.id == "1.3" }?.via, ["BSB “condemnation”"], "the BSB's English for the same word in this verse")
        XCTAssertEqual(found.matches.first { $0.id == "1.1" }?.via, ["STEPBible “No”", "BSB “no”"])
        XCTAssertEqual(found.matches.first { $0.id == "1.5" }?.english, ["loved"], "loved, loving and love are one word")
        XCTAssertEqual(found.unmatched, ["there", "now", "for", "who"])
        // Only small words: nothing to match by.
        XCTAssertEqual(WordMatch.match(selected: "of the", words: words, bsb: bsb), .init())
    }

    // MARK: 39: a word study starts where the word stands

    func testAWordStudysWordIsFoundInTheVersesBeingRead() {
        let verses: [(verse: Int, words: [ReferenceData.Word])] = [
            (27, [word(1, "kai", "and", "G2532", verse: 27)]),
            (28, [word(1, "agaposin", "loving", "G0025", verse: 28), word(2, "theon", "God", "G2316", verse: 28),
                  word(3, "agapao", "love", "G0025A", verse: 28)]),
        ]
        XCTAssertEqual(WordMatch.occurrences(of: "G0025", in: verses).map(\.id), ["28.1", "28.3"], "a meaning letter is the same word")
        XCTAssertEqual(WordMatch.occurrences(of: "G2316", in: verses).map(\.gloss), ["God"])
        XCTAssertTrue(WordMatch.occurrences(of: "G0026", in: verses).isEmpty)
    }

    func testFormsOfOneWordAreTheSameButShortWordsMustMatchWhole() {
        XCTAssertTrue(WordMatch.same("condemned", "condemnation"))
        XCTAssertTrue(WordMatch.same("Christ’s", "christ"))
        XCTAssertTrue(WordMatch.same("loves", "loving"))
        XCTAssertFalse(WordMatch.same("law", "lawless"))
        XCTAssertFalse(WordMatch.same("for", "forgive"))
        XCTAssertEqual(WordMatch.tokens("[who] are—in “Christ”"), ["who", "are", "in", "christ"])
    }

    // MARK: 43: handwriting read beside the text

    func testAHandwritingColumnNamesItsNoteAndDrawing() {
        XCTAssertEqual(HandwritingColumn.id(note: "abc", index: 2), "handwriting:abc#2")
        XCTAssertEqual(HandwritingColumn.parse("handwriting:abc#2")?.note, "abc")
        XCTAssertEqual(HandwritingColumn.parse("handwriting:abc#2")?.index, 2)
        XCTAssertEqual(HandwritingColumn.parse("handwriting:abc")?.index, 0)
        XCTAssertNil(HandwritingColumn.parse("matthew-henry"))
        XCTAssertNil(HandwritingColumn.parse("handwriting:"))
        XCTAssertEqual([HandwritingColumn.clamp(0.2), HandwritingColumn.clamp(2.5), HandwritingColumn.clamp(40)], [1, 2.5, 6])
    }

    func testTheWritingIsFittedAndDrawnABandAtATime() {
        let page = DrawingData(width: 3000, height: 4000, paper: "lined", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[1000, 1000, 0.5], [1600, 1040, 0.5]]),
            .init(tool: "pen", color: "ink", size: 4, points: [[1100, 2200, 0.5], [1500, 2260, 0.5]]),
        ], texts: [DrawingData.Text(x: 1200, y: 1500, width: 500, size: 30, color: "ink", text: "a\nb")])
        // What's written, with a margin, not the whole wide page.
        let region = HandwritingColumn.region(page, page: false)
        XCTAssertTrue(region.minX > 800 && region.minX < 996 && region.maxX >= 1700 && region.maxX < 1900, "\(region)")
        XCTAssertTrue(region.minY > 900 && region.maxY > 2264 && region.maxY < 2400, "\(region)")
        XCTAssertGreaterThanOrEqual(region.width, 1000, "never narrower than a third of the page")
        XCTAssertEqual(HandwritingColumn.region(page, page: true), CGRect(x: 0, y: 0, width: 3000, height: 4000))
        XCTAssertEqual(HandwritingColumn.region(DrawingData(height: 800, paper: "plain", strokes: []), page: false),
                       CGRect(x: 0, y: 0, width: 1000, height: 800), "an empty page shows whole")
        // Bands cover the region, each with the strokes reaching into it.
        let bands = HandwritingColumn.bands(page, region: region, band: 600)
        XCTAssertEqual(bands.first?.top ?? 0, Double(region.minY), accuracy: 0.001)
        XCTAssertEqual(bands.reduce(0) { $0 + $1.height }, Double(region.height), accuracy: 0.001)
        XCTAssertEqual(bands.first?.strokes, [0])
        XCTAssertEqual(bands.last?.strokes, [1])
        XCTAssertTrue(bands.dropFirst().dropLast().allSatisfy { $0.strokes.isEmpty })
    }

    func testAColumnSourcesCoverageComesFromItsEntries() {
        let source = OpenLibrary.ColumnSource(source: .init(id: "spurgeon-sermons", name: "Made-up sermons", short: "Sermons", licence: "Public domain (1855–1917)"),
                                              count: 2, overview: false)
        let entries = [OpenLibrary.ColumnEntry(verse: 3, last: 5, text: "a"), OpenLibrary.ColumnEntry(verse: 1, last: 999, text: "b", whole: true)]
        let c = SourceChoice.column(source, entries: entries, group: "Spurgeon", order: 9, start: 4, end: 4)
        XCTAssertEqual([c.onVerses, c.whole, c.inChapter], [1, 1, 2])
        XCTAssertEqual(c.reachText(chapter: "Example 1", verses: "1:4"), "On 1:4")
        XCTAssertEqual(c.era, "1855–1917")
    }

    // MARK: 44: formatting shown while typing, the text unchanged

    func testTheEditorFindsFormattingAsTheNoteShowsIt() {
        let text = "A **bold** and *it* and ==hi== 🙂 [✎ drawing 1]"
        let spans = NoteMarkup.spans(in: text)
        let ns = text as NSString
        XCTAssertEqual(spans.map(\.kind), [.bold, .italic, .highlight])
        XCTAssertEqual(spans.map { ns.substring(with: $0.content) }, ["bold", "it", "hi"])
        XCTAssertEqual(spans.map { ns.substring(with: $0.open) + ns.substring(with: $0.close) }, ["****", "**", "===="])
        XCTAssertEqual(NoteMarkup.placeholders(in: text).map { ns.substring(with: $0) }, ["[✎ drawing 1]"])
        // NoteBody draws the same runs formatted.
        XCTAssertEqual(NoteMarkup.spans(in: "*a* **b**").count, 2)
    }

    func testADrawingsPlaceholderIsKeptWhole() {
        let text = "Before [✎ drawing 1] after"
        let p = (text as NSString).range(of: "[✎ drawing 1]")
        XCTAssertEqual(NoteMarkup.protectedEdit(NSRange(location: p.location + 3, length: 0), in: text), p, "typing inside it selects it")
        XCTAssertEqual(NoteMarkup.protectedEdit(NSRange(location: NSMaxRange(p) - 1, length: 1), in: text), p, "a delete at its end selects it")
        XCTAssertNil(NoteMarkup.protectedEdit(p, in: text), "deleting it whole (the drawing) goes ahead")
        XCTAssertNil(NoteMarkup.protectedEdit(NSRange(location: p.location, length: 0), in: text), "typing just before it")
        XCTAssertNil(NoteMarkup.protectedEdit(NSRange(location: 0, length: 6), in: text))
        XCTAssertEqual(NoteMarkup.protectedEdit(NSRange(location: 2, length: 8), in: text), NSRange(location: 2, length: NSMaxRange(p) - 2))
    }

    func testBoldItalicAndHighlightGoOnAndOffInUTF16() {
        let text = "Grace 🙂 alone"
        let words = (text as NSString).range(of: "alone")
        let on = try! XCTUnwrap(NoteMarkup.toggled(text, words, "**"))
        XCTAssertEqual(on.text, "Grace 🙂 **alone**")
        XCTAssertEqual((on.text as NSString).substring(with: on.selection), "alone")
        let off = try! XCTUnwrap(NoteMarkup.toggled(on.text, on.selection, "**"))
        XCTAssertEqual(off.text, text)
        // A placeholder is never split: the selection grows to take it whole.
        let withDrawing = "See [✎ drawing 1] here"
        let cut = NSRange(location: 4, length: 5)
        XCTAssertEqual(NoteMarkup.toggled(withDrawing, cut, "==")?.text, "See ==[✎ drawing 1]== here")
        XCTAssertNil(NoteMarkup.toggled(text, NSRange(location: 3, length: 0), "*"), "nothing selected")
    }

    func testOneChangeReplacesOnlyWhatDiffers() {
        let d = NoteMarkup.difference("Grace 🙂 alone", "Grace 🙂 **alone**")
        XCTAssertEqual(d.range, NSRange(location: 9, length: 5), "markers either side: one change from the first to the last")
        XCTAssertEqual(d.replacement, "**alone**")
        XCTAssertEqual(NoteMarkup.difference("abc", "abXc").range, NSRange(location: 2, length: 0))
        let e = NoteMarkup.difference("a 🙂 b", "a 🙃 b")
        XCTAssertEqual(e.range.length, 2, "a whole surrogate pair")
        XCTAssertEqual(e.replacement, "🙃")
        let same = NoteMarkup.difference("same", "same")
        XCTAssertEqual([same.range.length, same.replacement.count], [0, 0])
    }

    // MARK: 42: quotations with their source

    func testAQuotationNamesItsWorkAndPlace() {
        let q = Quotation(words: "  Made-up words on the verse.\n", work: "Made-up Verse Notes", place: Quotation.place(book: "Psalms", chapter: 23, verse: 1, last: 3))
        XCTAssertEqual(q.text, "“Made-up words on the verse.”\n— Made-up Verse Notes, on Psalm 23:1–3")
        XCTAssertEqual(Quotation.appending(q, to: "My note.\n\n"), "My note.\n\n" + q.text)
        XCTAssertEqual(Quotation.appending(q, to: ""), q.text)
        XCTAssertEqual(Quotation.place(book: "Romans", chapter: 8, verse: 1, last: 999), "on Romans 8")
        XCTAssertEqual(Quotation.place(book: "Romans", chapter: 8, verse: 12, last: 999), "on Romans 8:12 and following")
        XCTAssertEqual(Quotation.place(book: "Romans", chapter: 8, verse: 28, last: 28), "on Romans 8:28")
        // The source's own words, whatever the case, spacing and quotes asked with.
        XCTAssertEqual(Quotation.find("THE made-up  words \"kept\"", in: "Made-up note on verse three: the made-up words “kept” here."),
                       "the made-up words “kept”")
        XCTAssertNil(Quotation.find("not there", in: "Made-up note."))
    }

    /// Words shown in quotation marks (note cards, Daily Review, drafts, highlights): a mark the
    /// words already open or close with isn't doubled, and the words are kept as they are.
    func testQuotedWordsDontDoubleTheirOwnMarks() {
        XCTAssertEqual(Quotation.marked("made-up words"), "“made-up words”")
        XCTAssertEqual(Quotation.marked("“Made-up words of a speaker;"), "“Made-up words of a speaker;”")
        XCTAssertEqual(Quotation.marked("the end of a speech.”"), "“the end of a speech.”")
        XCTAssertEqual(Quotation.marked("“A whole speech.”"), "“A whole speech.”")
        XCTAssertEqual(Quotation.marked("‘Inner words,’ he said"), "“‘Inner words,’ he said”", "a single mark is a quotation within")
        XCTAssertEqual(Quotation.marked("the words \"kept\""), "“the words \"kept\"”", "a straight mark is an inner quotation's")
        XCTAssertEqual(Quotation.marked(""), "", "a sermon's own page is on no words")
        let q = Quotation(words: "“Made-up words.”", work: "Made-up Notes", place: "")
        XCTAssertEqual(q.text, "“Made-up words.”\n— Made-up Notes")
    }
}

/// The `quote` op (ClaudeOps): a commentary's words into a note, found in the library, never retyped.
@MainActor
final class QuoteOpTests: XCTestCase {
    func testClaudeQuotesACommentaryIntoANoteWithItsSource() throws {
        let aids = StudyAidsTests()
        try aids.setUpWithError()
        defer { try? aids.tearDownWithError() }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let empty = aids.folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             reference: ReferenceData(folder: empty), vault: VaultData(folder: empty), openLibrary: aids.library,
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: empty))
        model.location = .init(book: "Example", chapter: 1)
        let note = try model.actions.newNote(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2), body: "My note.")
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "quote Verse Notes", "ops": ops], name: "test", model: model)
        }
        let report = run([["op": "quote", "note": note.uid, "source": "verse", "passage": "Example 1:3", "words": "the MADE-UP words \"kept\""]])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.body(note), "My note.\n\n“the made-up words \"kept\"”\n— Made-up Verse Notes, on Example 1:3",
                       "the library's own words (its straight quotes), not those asked with")
        // As a draft Claude wrote, accepted: the note's history says so.
        let latest = try XCTUnwrap(model.actions.revisions(of: note.uid).first)
        XCTAssertEqual(latest.draftUID.flatMap { model.actions.draft($0) }?.author, "Claude")
        // Again: nothing to do. Without words, the whole note on the verses (the first starting there).
        XCTAssertEqual(run([["op": "quote", "note": note.uid, "source": "Made-up Verse Notes", "passage": "Example 1:3",
                             "words": "the made-up words \"kept\""]]).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "quote", "note": note.uid, "source": "Verse", "passage": "Example 1:4"]]).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.actions.body(note).hasSuffix("“Made-up note on verses three and four.”\n— Made-up Verse Notes, on Example 1:3–4"))
        // Nothing done for an unknown work, words not in its notes, or a work whose nearest note is earlier.
        for (op, problem) in [(["source": "Nowhere", "passage": "Example 1:3"], "No commentary “Nowhere”"),
                              (["source": "verse", "passage": "Example 1:3", "words": "not in it"], "Those words are not in"),
                              (["source": "Early", "passage": "Example 1:4"], "no note on Example 1:4")] {
            let refused = run([op.merging(["op": "quote", "note": note.uid]) { a, _ in a }])
            XCTAssertFalse(refused.ran)
            XCTAssertTrue(refused.problems.contains { $0.contains(problem) }, "\(refused.problems)")
        }
    }
}
