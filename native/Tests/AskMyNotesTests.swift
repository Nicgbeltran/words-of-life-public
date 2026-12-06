import SwiftData
import XCTest

/// Ask my notes (AskMyNotes.swift) with a fake model and made-up notes: the retrieval tool over the
/// app's own search, numbering and citing sources, the answers it refuses to show, and opening
/// what a citation cites. Labs keeps it off until it's turned on.
@MainActor
final class AskMyNotesTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: try XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }

    // MARK: An unfinished question (lane ask-unfinished-question, W2-06)

    /// The question being typed is kept per window and tab (StudyDrafts) until it's asked or emptied,
    /// so closing the tab or applying a layout never loses it; another window's or tab's is its own.
    func testAnUnfinishedQuestionIsKeptPerWindowAndTabUntilAsked() throws {
        let store = FileManager.default.temporaryDirectory.appending(path: "ask-draft-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: store) }
        let tab = StudyDrafts.ask(store, slot: 0, host: TabPage.askNotes.id)
        let sheet = StudyDrafts.ask(store, slot: 0)
        let otherWindow = StudyDrafts.ask(store, slot: 1, host: TabPage.askNotes.id)
        XCTAssertTrue(StudyDrafts.keepAsk("What have I written about rest", tab))
        XCTAssertEqual(StudyDrafts.read(StudyDrafts.Ask.self, tab)?.text, "What have I written about rest")
        XCTAssertNil(StudyDrafts.read(StudyDrafts.Ask.self, sheet))
        XCTAssertNil(StudyDrafts.read(StudyDrafts.Ask.self, otherWindow))
        XCTAssertTrue(StudyDrafts.keepAsk("  \n", tab), "an emptied field")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tab.path), "an emptied field keeps no file")
        XCTAssertTrue(StudyDrafts.keepAsk("Another", sheet))
        StudyDrafts.remove(sheet)
        XCTAssertNil(StudyDrafts.read(StudyDrafts.Ask.self, sheet), "asked: gone")
    }

    // MARK: Labs

    func testAskMyNotesIsOffUntilTurnedOn() {
        XCTAssertFalse(Labs.askMyNotes(defaults), "a new device: off")
        XCTAssertEqual(Labs.askModel(defaults), .automatic)
        defaults.set(true, forKey: Labs.askMyNotesKey)
        defaults.set("llama", forKey: Labs.askModelKey)
        XCTAssertTrue(Labs.askMyNotes(defaults))
        XCTAssertEqual(Labs.askModel(defaults), .llama)
        defaults.set("nonsense", forKey: Labs.askModelKey)
        XCTAssertEqual(Labs.askModel(defaults), .automatic)
    }

    // MARK: Retrieval

    func testAQuestionBecomesSearchWords() {
        XCTAssertEqual(AskRetrieval.terms("What have I written about anxiety and rest?"), ["anxiety", "rest"])
        XCTAssertEqual(AskRetrieval.terms("Did I ever note anything on suffering and God’s promises?"), ["suffer", "god", "promis"])
        XCTAssertEqual(AskRetrieval.terms("Where did I write “the peace of God”?"), ["the peace of god"])
        XCTAssertEqual(AskRetrieval.terms("What did I say on Example 1 about grace?", isPassage: { $0 == "Example 1" }), ["Example 1", "grace"])
        XCTAssertEqual(AskRetrieval.terms("What did I write?"), [], "nothing to search for")
        // A book's name is a passage only as a name: "a job" is a word, "Job" the book.
        let books: (String) -> Bool = { ["job", "job 1", "john 3", "1 john 3", "1 john", "mark"].contains($0.lowercased()) }
        XCTAssertEqual(AskRetrieval.terms("Who am I praying for about a job?", isPassage: books), ["pray", "job"])
        XCTAssertEqual(AskRetrieval.terms("What did I write on Job?", isPassage: books), ["Job"])
        XCTAssertEqual(AskRetrieval.terms("Notes on 1 John 3 and 1 John?", isPassage: books), ["1 John 3", "1 John"])
        XCTAssertEqual(AskRetrieval.filterQuery("job"), "\"job\"", "a word is searched as a word")
        XCTAssertEqual(AskRetrieval.filterQuery("the peace of god"), "\"the peace of god\"")
        XCTAssertEqual(AskRetrieval.filterQuery("Job"), "Job")
        XCTAssertEqual(AskRetrieval.filterQuery("1 John 3"), "1 John 3")
        XCTAssertEqual(AskRetrieval.terms(String(repeating: "alpha beta gamma delta ", count: 4)).count, 4, "each word once")
        XCTAssertEqual(AskRetrieval.excerpt("Typed ![Handwritten note](drawing:abc) **bold**\n\n  two   spaces"), "Typed bold\ntwo spaces")
        XCTAssertEqual(AskRetrieval.excerpt(String(repeating: "a", count: 600)).count, 501)
    }

    /// The tool numbers each source once, however many searches find it, and the model reads them so.
    func testTheToolNumbersSourcesOnce() async {
        let search = FakeAskSearch(hits: [
            "rest": [.note("a", "Example 1:2", "Rest is trust."), .note("b", "Example 1:4", "Grace and rest.")],
            "grace": [.note("b", "Example 1:4", "Grace and rest."), .note("c", "Example 1:1", "Grace first.")],
        ])
        let book = AskSourceBook()
        let tool = SearchMyNotesTool(search: search, book: book)
        let first = await tool.run("rest")
        XCTAssertEqual(first, "[1] Note, Example 1:2 (1 Oct 2026):\nRest is trust.\n\n[2] Note, Example 1:4 (1 Oct 2026):\nGrace and rest.")
        let second = try? await tool.call(arguments: .object(["keywords": "grace"]))
        XCTAssertEqual(second?.hasPrefix("[2] Note, Example 1:4"), true, "a source found again keeps its number")
        XCTAssertTrue(second?.contains("[3] Note, Example 1:1") == true)
        let numbers = await book.sources.map(\.number)
        XCTAssertEqual(numbers, [1, 2, 3])
        let none = await tool.run("baptism")
        XCTAssertEqual(none, "Nothing in their notes, highlights or prayers matches “baptism”.")
        XCTAssertEqual(tool.parameters.problems(.object(["keywords": "rest"])), [])
        // Twelve at most, so Apple's model can read them all.
        let many = (1...20).map { AskHit.note("n\($0)", "Example 1:1", "Note \($0)") }
        let full = AskSourceBook()
        let registered = await full.register(many)
        XCTAssertEqual(registered.count, AskSourceBook.most)
    }

    /// The app's own searches over made-up notes: the notes list's words (typed words, tags), the
    /// highlights' words, the prayer list, ranked by how many of the question's words each matches.
    func testTheStudySearchFindsNotesHighlightsAndPrayers() async throws {
        let model = makeModel()
        let a = model.actions
        let both = try a.newNote(try anchor(2), body: "Patience in waiting is a kind of rest.")
        let one = try a.newNote(try anchor(1), body: "Patience with people, written on Monday.")
        let tagged = try a.newNote(try anchor(4), body: "Nothing about it in the words.", tags: ["waiting"])
        let gone = try a.newNote(try anchor(1), body: "A rest note that was deleted.")
        try a.trash(gone)
        let mark = try a.highlight(try anchor(4), color: "gold")
        _ = try a.addPrayer(title: "Rest for Sam", body: "That Sam would rest and not worry.")
        _ = try a.addPrayer(title: "The building", body: "Wisdom about the lease.")
        model.changed()

        let search = StudyNotesSearch(model: model, byMeaning: false)
        let hits = await search.search("What have I written about patience and rest?")
        let targets = hits.map(\.target)
        XCTAssertEqual(targets.first, .note(both.uid), "the note with both words first")
        XCTAssertTrue(targets.contains(.note(one.uid)))
        XCTAssertFalse(targets.contains(.note(gone.uid)), "a deleted note isn't a source")
        XCTAssertTrue(hits.contains { $0.kind == "Prayer" && $0.heading == "Rest for Sam" }, "\(hits.map(\.heading))")
        XCTAssertFalse(hits.contains { $0.heading == "The building" })
        XCTAssertEqual(hits.first?.kind, "Note")
        XCTAssertEqual(hits.first?.heading, "Example 1:2")
        XCTAssertTrue(hits.first?.text.contains("Patience in waiting is a kind of rest.") == true)
        XCTAssertTrue(hits.first?.text.contains("On the words:") == true, "the words the note is on")
        // A tag finds its note; a highlight's own words find it.
        let byTag = await search.search("waiting")
        XCTAssertTrue(byTag.map(\.target).contains(.note(tagged.uid)))
        let byQuote = await search.search("gracious")
        XCTAssertTrue(byQuote.map(\.target).contains(.highlight(mark.uid)), "\(byQuote.map(\.target))")
        XCTAssertEqual(byQuote.first { $0.target == .highlight(mark.uid) }?.kind, "Highlight")
        // Nothing about it: nothing.
        let none = await search.search("baptism")
        XCTAssertEqual(none, [])
    }

    /// wol-1015-ask-search-scans: a question's words are looked for in one pass over the notes and
    /// one over the highlights, however many words it has. Before, each word went through the notes
    /// list's whole search on its own: two passes a word, on the main actor.
    func testAQuestionSearchesTheStudyOnceWhateverItsWords() async throws {
        let model = makeModel()
        let a = model.actions
        let both = try a.newNote(try anchor(2), body: "Patience in waiting is a kind of rest.")
        let tagged = try a.newNote(try anchor(4), body: "Nothing about it in the words.", tags: ["waiting"])
        let mark = try a.highlight(try anchor(4), color: "gold")
        _ = try a.addPrayer(title: "Rest for Sam", body: "That Sam would rest and not worry.")
        model.changed()
        let question = "Where have I written about patience, waiting, rest and grace in Example 1?"
        let terms = AskRetrieval.terms(question, isPassage: { model.passageQuery($0) != nil })
        XCTAssertGreaterThanOrEqual(terms.count, 5, "\(terms)")
        let search = StudyNotesSearch(model: model, byMeaning: false)
        let before = model.studyScans
        let hits = await search.search(question)
        XCTAssertEqual(model.studyScans - before, 2, "one pass over the notes and one over the highlights for all \(terms.count) words")
        // What each word finds through the notes list's own search, counted as before.
        XCTAssertEqual(hits.first?.target, .note(both.uid), "the note matching the most words first")
        XCTAssertTrue(hits.map(\.target).contains(.note(tagged.uid)))
        XCTAssertTrue(hits.map(\.target).contains(.highlight(mark.uid)), "the passage finds the highlight on it")
        XCTAssertTrue(hits.contains { $0.kind == "Prayer" && $0.heading == "Rest for Sam" })
        for term in terms {
            var filter = NoteFilter()
            filter.query = AskRetrieval.filterQuery(term)
            filter.view = "All"
            let one = Set(model.allNotes(filter).map { AskSource.Target.note($0.uid) } + model.allHighlights(filter).map { .highlight($0.uid) })
            XCTAssertTrue(one.isSubset(of: Set(hits.map(\.target))) || hits.count == search.most, "\(term) finds what the list finds")
        }
    }

    /// wol-1016-ask-search-worker: the study is read once after each change, into plain values,
    /// and each question's words are matched against that on a worker; a second question with the
    /// study unchanged reads no record again, and a change is seen by the next question.
    func testASecondQuestionReadsTheStudyOnlyAfterItChanges() async throws {
        let model = makeModel()
        let a = model.actions
        let first = try a.newNote(try anchor(2), body: "Patience in waiting is a kind of rest.")
        _ = try a.addPrayer(title: "Rest for Sam", body: "That Sam would rest and not worry.")
        model.changed()
        let before = model.studyScans
        let one = await StudyNotesSearch(model: model, byMeaning: false).search("patience and rest")
        XCTAssertEqual(one.first?.target, .note(first.uid))
        XCTAssertEqual(model.studyScans - before, 2, "one pass over the notes and one over the highlights")
        let two = await StudyNotesSearch(model: model, byMeaning: false).search("rest")
        XCTAssertEqual(model.studyScans - before, 2, "the study unchanged: nothing read again")
        XCTAssertTrue(two.contains { $0.kind == "Prayer" && $0.heading == "Rest for Sam" })
        let later = try a.newNote(try anchor(4), body: "Rest again, written later.")
        model.changed()
        let three = await StudyNotesSearch(model: model, byMeaning: false).search("rest")
        XCTAssertEqual(model.studyScans - before, 4, "a change is read once more")
        XCTAssertTrue(three.map(\.target).contains(.note(later.uid)), "the new note is found")
    }

    /// Search by meaning runs once for the same words in one question (the model may search them
    /// again, and Ask asks again after an answer it can't read); other words search again.
    func testMeaningIsSearchedOnceForTheSameWordsInAQuestion() async throws {
        let model = makeModel()
        let close = try model.actions.newNote(try anchor(2), body: "Abide in Him.")
        model.changed()
        let calls = Counter()
        let search = StudyNotesSearch(model: model, byMeaning: true, closeNotes: { words, _ in
            calls.add(words)
            return [(uid: close.uid, score: 0.8)]
        })
        let first = await search.search("remaining in Christ")
        XCTAssertEqual(first.map(\.target), [.note(close.uid)], "a note close in meaning is a source")
        _ = await search.search("remaining in Christ")
        XCTAssertEqual(calls.words, ["remaining in Christ"])
        _ = await search.search("union with Christ")
        XCTAssertEqual(calls.words, ["remaining in Christ", "union with Christ"])
        // A new question starts again (Ask makes a search for each).
        _ = await StudyNotesSearch(model: model, byMeaning: true, closeNotes: { words, _ in calls.add(words); return [] }).search("remaining in Christ")
        XCTAssertEqual(calls.words.count, 3)
    }

    /// The words search by meaning was asked for, in order.
    @MainActor final class Counter {
        var words: [String] = []
        func add(_ words: String) { self.words.append(words) }
    }

    // MARK: Citations

    func testCitationsMapToTheSourcesGiven() {
        let known = Dictionary(uniqueKeysWithValues: [1, 2, 3].map { ($0, AskSource(number: $0, target: .note("n\($0)"), kind: "Note", heading: "H\($0)", detail: "", text: "")) })
        let (text, cited) = AskMyNotes.compose([("You wrote X.", [2]), ("And Y [7].", [1, 7]), ("Z.", [9]), ("W", [3, 3]), ("", [1]), ("Why?", [2, 1])], known: known)
        XCTAssertEqual(text, "You wrote X [2]. And Y [1]. W [3] Why [2][1]?", "a sentence resting on no source it was given is dropped")
        XCTAssertEqual(cited.map(\.number), [2, 1, 3], "in the order the answer cites them")
        // Links in the sheet: each [n] opens source n.
        let linked = AskMyNotesSheet.linked("Rest [1][3].")
        let links = linked.runs.compactMap(\.link)
        XCTAssertEqual(links.map(\.absoluteString), ["wol-ask://source/1", "wol-ask://source/3"])
        XCTAssertEqual(String(linked.characters), "Rest [1][3].")
        let answer = AskAnswer(outcome: .answered, text: "", cited: [known[1]!], consulted: [known[1]!, known[3]!], modelName: "")
        XCTAssertEqual(AskMyNotesSheet.source(links[1], in: answer)?.number, 3)
        XCTAssertNil(AskMyNotesSheet.source(URL(string: "https://example.com/1")!, in: answer))
        XCTAssertEqual(answer.uncited.map(\.number), [3])
    }

    /// An answer is shown only when the model says the sources answer it and cites one it was given.
    func testAnAnswerWithoutAGivenSourceIsNotShown() {
        let sources = [AskSource(number: 1, target: .note("a"), kind: "Note", heading: "H", detail: "", text: "Rest.")]
        func outcome(_ json: String) -> AskAnswer { AskMyNotes.answer(try! JSONValue(json: json), consulted: sources, modelName: "Fake") }
        let shown = outcome(#"{"found":true,"sentences":[{"text":"Rest is trust.","sources":[1]},{"text":"God promises rest to all.","sources":[4]}]}"#)
        XCTAssertEqual(shown.outcome, .answered)
        XCTAssertEqual(shown.text, "Rest is trust [1].", "the sentence on a source it wasn't given isn't shown")
        let invented = outcome(#"{"found":true,"sentences":[{"text":"Invented.","sources":[4]}]}"#)
        XCTAssertEqual(invented.outcome, .notInNotes, "no sentence rests on a source it was given: nothing shown")
        XCTAssertEqual(invented.text, AskMyNotes.notInNotes)
        XCTAssertEqual(invented.consulted.map(\.number), [1], "what came closest is still listed")
        XCTAssertEqual(outcome(#"{"found":false,"sentences":[{"text":"Maybe rest.","sources":[1]}]}"#).outcome, .notInNotes, "it said the sources don't answer it")
        XCTAssertEqual(outcome(#"{"found":true,"sentences":[]}"#).outcome, .notInNotes)
    }

    // MARK: Asking

    func testNothingFoundSaysSoWithoutAskingTheModel() async throws {
        let model = FakeLanguageModel()
        let answer = try await AskMyNotes(model: model, search: FakeAskSearch(hits: [:])).ask("What did I write about baptism?")
        XCTAssertEqual(answer.outcome, .nothingFound)
        XCTAssertEqual(answer.text, AskMyNotes.nothingFound)
        XCTAssertEqual(model.sessions, 0, "no model asked")
        XCTAssertTrue(answer.consulted.isEmpty)
    }

    func testWithNoModelTheMatchesAreStillListed() async throws {
        let model = FakeLanguageModel()
        model.availability = .unavailable("Apple Intelligence is off")
        let search = FakeAskSearch(hits: ["*": [.note("a", "Example 1:2", "Rest is trust.")]])
        let answer = try await AskMyNotes(model: model, search: search).ask("rest?")
        XCTAssertEqual(answer.outcome, .noModel("Apple Intelligence is off"))
        XCTAssertEqual(answer.consulted.map(\.target), [.note("a")])
        XCTAssertEqual(model.sessions, 0)
    }

    /// The whole question with a fake model: it reads the sources found for the question, searches
    /// again with its own words (the tool), and cites a source from each; its citations map back.
    func testAQuestionIsAnsweredFromTheSourcesItCites() async throws {
        let search = FakeAskSearch(hits: [
            "What helps when I'm anxious?": [.note("a", "Example 1:2", "Pray before email."), .note("b", "Example 1:4", "Keep Sunday afternoon free.")],
            "worry prayer": [.note("b", "Example 1:4", "Keep Sunday afternoon free."), .note("c", "Example 1:1", "Name one worry each night.")],
        ])
        let model = FakeLanguageModel([.init(tool: ("searchMyNotes", .object(["keywords": "worry prayer"])), .json(.object([
            "found": true, "sentences": .array([.object(["text": "You wrote to pray before email.", "sources": .array([1])]),
                                                .object(["text": "And to name one worry each night.", "sources": .array([3])])]),
        ])))])
        let answer = try await AskMyNotes(model: model, search: search).ask("  What helps when I'm anxious?  ")
        XCTAssertEqual(answer.outcome, .answered)
        XCTAssertEqual(answer.text, "You wrote to pray before email [1]. And to name one worry each night [3].")
        XCTAssertEqual(answer.cited.map(\.target), [.note("a"), .note("c")])
        XCTAssertEqual(answer.consulted.map(\.number), [1, 2, 3])
        XCTAssertEqual(answer.uncited.map(\.number), [2])
        XCTAssertEqual(answer.modelName, "Fake model")
        let call = try XCTUnwrap(model.calls.first)
        XCTAssertEqual(call.instructions, AskMyNotes.instructions)
        XCTAssertEqual(call.schema, AskMyNotes.schema)
        XCTAssertEqual(call.options, AskMyNotes.options)
        XCTAssertEqual(call.toolNames, ["searchMyNotes"])
        XCTAssertTrue(call.prompt.contains("The question: What helps when I'm anxious?"))
        XCTAssertTrue(call.prompt.contains("[1] Note, Example 1:2 (1 Oct 2026):\nPray before email."), call.prompt)
        XCTAssertFalse(call.prompt.contains("Name one worry"), "the tool's later sources weren't in the first prompt")
        XCTAssertEqual(call.toolOutput?.contains("[3] Note, Example 1:1"), true, "the tool's new source took the next number")
    }

    func testTooMuchToReadAsksAgainWithTheThreeClosest() async throws {
        let hits = (1...5).map { AskHit.note("n\($0)", "Example 1:1", "Note \($0) on rest.") }
        let model = FakeLanguageModel([
            .init(.error(LocalModelError.exceededContext)),
            .init(.json(.object(["found": true, "sentences": .array([.object(["text": "Rest.", "sources": .array([2])])])]))),
        ])
        let answer = try await AskMyNotes(model: model, search: FakeAskSearch(hits: ["*": hits])).ask("rest?")
        XCTAssertEqual(answer.outcome, .answered)
        XCTAssertEqual(model.calls.count, 2)
        XCTAssertTrue(model.calls[1].prompt.contains("[3] Note"))
        XCTAssertFalse(model.calls[1].prompt.contains("[4] Note"), "three sources only")
        XCTAssertEqual(model.calls[1].toolNames, [], "no more searching")
    }

    /// An answer of the wrong shape (or one Apple's model can't read back) is asked for once more,
    /// from a fresh session; wrong twice, it fails.
    func testAModelAnswerOfTheWrongShapeIsAskedForAgainOnce() async throws {
        let wrong = FakeLanguageModel.Step(.json(.object(["answer": "Rest [1]."])))  // the old shape
        let model = FakeLanguageModel([wrong, wrong])
        let search = FakeAskSearch(hits: ["*": [.note("a", "H", "Rest.")]])
        do {
            _ = try await AskMyNotes(model: model, search: search).ask("rest?")
            XCTFail("an answer missing found and sentences is refused")
        } catch {
            XCTAssertEqual(error as? LocalModelError, .schemaMismatch(["$.found: missing", "$.sentences: missing", "$.answer: not in the schema"]))
        }
        XCTAssertEqual(model.sessions, 2)

        let recovers = FakeLanguageModel([
            .init(.error(LocalModelError.unreadable("Failed to deserialize a Generable type from model output"))),
            .init(.json(.object(["found": true, "sentences": .array([.object(["text": "Rest.", "sources": .array([1])])])]))),
        ])
        let answer = try await AskMyNotes(model: recovers, search: search).ask("rest?")
        XCTAssertEqual(answer.outcome, .answered)
        XCTAssertEqual(answer.text, "Rest [1].")
        XCTAssertEqual(recovers.sessions, 2, "a fresh session for the second try")
        // Any other stop (a guardrail, say) isn't asked again.
        let refused = FakeLanguageModel([.init(.error(LocalModelError.stopped("guardrail")))])
        do { _ = try await AskMyNotes(model: refused, search: search).ask("rest?"); XCTFail() } catch {
            XCTAssertEqual(error as? LocalModelError, .stopped("guardrail"))
        }
        XCTAssertEqual(refused.sessions, 1)
    }

    // MARK: Opening what's cited

    func testACitationOpensWhatItCites() throws {
        let model = makeModel()
        let note = try model.actions.newNote(try anchor(2), body: "Rest is trust.")
        let mark = try model.actions.highlight(try anchor(4), color: "gold")
        let source = { (target: AskSource.Target) in AskSource(number: 1, target: target, kind: "", heading: "", detail: "", text: "") }

        XCTAssertTrue(AskMyNotes.open(source(.note(note.uid)), in: model))
        XCTAssertEqual(model.editing?.noteUID, note.uid, "the cited note opens in the editor")
        XCTAssertEqual(model.selection?.start, 2, "at its verse in the reader")

        model.editing = nil
        XCTAssertTrue(AskMyNotes.open(source(.highlight(mark.uid)), in: model))
        XCTAssertEqual(model.targetMarkUID, mark.uid)
        XCTAssertEqual(model.selection?.start, 4)

        XCTAssertTrue(AskMyNotes.open(source(.prayer("p", noteUID: note.uid)), in: model))
        XCTAssertEqual(model.editing?.noteUID, note.uid, "a prayer on a note opens its note")
        XCTAssertTrue(AskMyNotes.open(source(.prayer("p", noteUID: nil)), in: model))
        XCTAssertTrue(model.showingPrayer, "a request on no note: the Prayer page")

        model.editing = nil
        XCTAssertFalse(AskMyNotes.open(source(.note("gone")), in: model))
        XCTAssertNil(model.editing)
        XCTAssertEqual(model.message, "That note isn’t in your study any more")
    }
}
