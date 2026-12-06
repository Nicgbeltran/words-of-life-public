import SwiftData
import XCTest

/// Lane F of docs/newcomer-walkthrough.md's ideas: finding things and getting around
/// (docs/native-plan.md, "Finding things later"). Titles (idea 6) first.
@MainActor
final class NoteTitleTests: XCTestCase {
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
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }

    func testATitleIsKeptInPlaceAndHistoryKeepsTheOldName() throws {
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let note = try actions.newNote(anchor(1), body: "Held by God", title: "  Sunday\n morning  ")
        XCTAssertEqual(note.title, "Sunday morning", "one line, spaces run together")
        XCTAssertTrue(try actions.retitle(note, to: "Held by God"))
        XCTAssertFalse(try actions.retitle(note, to: " Held  by God "), "the same title again changes nothing")
        // No revision for a name: the words keep their own history.
        XCTAssertEqual(actions.revisions(of: note.uid).count, 1)
        let logged = actions.fetch(HistoryEvent.self).filter { $0.kind == "note-titled" }
        XCTAssertEqual(logged.map(\.detail), ["“Sunday morning” → “Held by God”"])
        XCTAssertTrue(try actions.retitle(note, to: ""))
        XCTAssertEqual(note.title, "")
        XCTAssertThrowsError(try actions.retitle(note, to: String(repeating: "x", count: 201)))
        try actions.trash(note)
        XCTAssertThrowsError(try actions.retitle(note, to: "In Trash"))
    }

    func testTheEditorSavesTheTitleWithTheWords() throws {
        let model = makeModel()
        model.newNote(on: try anchor(2))
        model.editorText = "Grace"
        model.editingTitle = "A gift"
        XCTAssertTrue(try XCTUnwrap(model.editing).isUnsaved)
        model.save()
        let uid = try XCTUnwrap(model.editing?.noteUID)
        let note = try XCTUnwrap(model.actions.note(uid))
        XCTAssertEqual(note.title, "A gift")
        XCTAssertFalse(try XCTUnwrap(model.editing).isUnsaved)
        // Only the title changed: Save is offered, saves it, and makes no revision.
        model.editingTitle = "A free gift"
        XCTAssertTrue(try XCTUnwrap(model.editing).isUnsaved)
        model.save()
        XCTAssertEqual(note.title, "A free gift")
        XCTAssertEqual(model.actions.revisions(of: uid).count, 1)
        // Discard puts the saved title back.
        model.editingTitle = "Something else"
        model.discardChanges()
        XCTAssertEqual(model.editing?.titleText, "A free gift")
        // A title typed but not saved is saved before another note takes the editor (lane S2 step 2:
        // the note saves itself rather than asking).
        model.editingTitle = "Not saved"
        XCTAssertTrue(model.newNote(on: try anchor(4)))
        XCTAssertEqual(note.title, "Not saved")
        XCTAssertEqual(model.actions.revisions(of: uid).count, 1, "a title alone makes no revision")
    }

    func testAnUnsavedNoteFromAnEarlierVersionStillReadsBack() throws {
        // As keepUnsaved wrote it before titles: no "title" or "savedTitle".
        let old = #"{"anchor":{"resource":"NASB95","book":"Example","chapter":1,"start":1,"end":1,"sourceHash":"x","quote":"q","startOffset":0,"endOffset":1,"contextBefore":"","contextAfter":""},"otherHeads":[],"body":"Typed","original":"","tags":[]}"#
        let e = try JSONDecoder().decode(AppModel.Editing.self, from: Data(old.utf8))
        XCTAssertEqual(e.titleText, "")
        XCTAssertTrue(e.isUnsaved)
        XCTAssertFalse(e.titleChanged)
    }

    func testCardsAndSearchFindATitle() throws {
        let model = makeModel()
        _ = try model.actions.newNote(anchor(1), body: "Words on the page", title: "Held by God")
        _ = try model.actions.newNote(anchor(2), body: "Something else")
        model.changed()
        model.filter.query = "held by"
        XCTAssertEqual(model.allNotes().map(\.title), ["Held by God"])
    }

    func testClaudeNamesNotes() throws {
        let model = makeModel()
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "t", "model": "claude-opus-5-5", "request": "name my note", "ops": ops], name: "t", model: model)
        }
        let made = run([["op": "addNote", "passage": "Example 1:2", "body": "Grace is a gift.", "title": "The gift", "as": "n"]])
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        let uid = try XCTUnwrap(made.outcomes.first?.made["note"])
        let note = try XCTUnwrap(model.actions.note(uid))
        XCTAssertEqual(note.title, "The gift")
        // A title alone changes the name, not the words.
        let renamed = run([["op": "editNote", "note": uid, "title": "Grace, a gift"]])
        XCTAssertEqual(renamed.outcomes.map(\.status), ["did"])
        XCTAssertEqual(note.title, "Grace, a gift")
        XCTAssertEqual(model.actions.revisions(of: uid).count, 1)
        XCTAssertEqual(run([["op": "editNote", "note": uid, "title": "Grace, a gift"]]).outcomes.map(\.status), ["skip"])
        // The same note again with a new title names it; "" takes the title off.
        XCTAssertEqual(run([["op": "addNote", "passage": "Example 1:2", "body": "Grace is a gift.", "title": "Gift"]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual(note.title, "Gift")
        XCTAssertEqual(run([["op": "editNote", "note": uid, "title": ""]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual(note.title, "")
        XCTAssertFalse(run([["op": "editNote", "note": uid, "title": 3]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "editNote", "note": uid]]).problems.isEmpty)
    }
}

/// Typed, handwritten and mixed notes in All notes (idea 58), worked out from their words.
@MainActor
final class NoteContentFilterTests: XCTestCase {
    func testWhatANoteHolds() {
        let id = "0a1b2c3d-0000-4000-8000-000000000001"
        XCTAssertEqual(NoteFilter.Content(body: "Just words"), .typed)
        XCTAssertEqual(NoteFilter.Content(body: DrawingFormat.reference(id)), .handwritten)
        XCTAssertEqual(NoteFilter.Content(body: "\n\n" + DrawingFormat.reference(id) + "\n"), .handwritten, "blank lines aren't words")
        XCTAssertEqual(NoteFilter.Content(body: "Heard today\n\n" + DrawingFormat.reference(id)), .mixed)
        XCTAssertNil(NoteFilter.Content(body: "  "))
        // Kept in a saved filter as the web app's definition (server/filters.py `content`).
        let f = NoteFilter(content: "handwritten")
        XCTAssertEqual(f.definition["content"] as? String, "handwritten")
        XCTAssertEqual(NoteFilter(definition: f.definition), f)
        XCTAssertEqual(NoteFilter(definition: ["content": "drawn"]).content, "", "an unknown kind is left out")
    }

    func testAllNotesNarrowsByKindWithTheRestOfTheFilter() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [60, 40, 0.5]]),
        ]))
        let typed = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Grace typed")
        let written = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 2, end: 2), body: DrawingFormat.reference(drawing.uid))
        let both = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 4, end: 4),
                                             body: "Grace beside it\n\n" + DrawingFormat.reference(drawing.uid), tags: ["sunday"])
        model.changed()
        func uids(_ content: String, query: String = "", tag: String = "") -> [String] {
            var f = NoteFilter(content: content)
            f.query = query
            f.tagUID = tag
            return model.allNotes(f).map(\.uid).sorted()
        }
        XCTAssertEqual(uids("typed"), [typed.uid])
        XCTAssertEqual(uids("handwritten"), [written.uid])
        XCTAssertEqual(uids("mixed"), [both.uid])
        XCTAssertEqual(uids(""), [typed.uid, written.uid, both.uid].sorted())
        XCTAssertEqual(uids("mixed", query: "grace"), [both.uid])
        XCTAssertEqual(uids("typed", query: "beside"), [])
        let sunday = try XCTUnwrap(model.actions.fetch(Tag.self).first)
        XCTAssertEqual(uids("mixed", tag: sunday.uid), [both.uid])
        XCTAssertEqual(uids("handwritten", tag: sunday.uid), [])
        // Claude's saveFilter takes the kind too, and refuses one it doesn't know.
        let saved = ClaudeOps.run(["id": "t", "model": "claude-opus-5-5", "request": "save my sermon pages",
                                   "ops": [["op": "saveFilter", "name": "By hand", "content": "handwritten"]]], name: "t", model: model)
        XCTAssertTrue(saved.problems.isEmpty, "\(saved.problems)")
        XCTAssertEqual(model.actions.savedFilters().first?.filter.content, "handwritten")
        let refused = ClaudeOps.run(["id": "u", "model": "claude-opus-5-5", "request": "save",
                                     "ops": [["op": "saveFilter", "name": "Odd", "content": "drawn"]]], name: "u", model: model)
        XCTAssertFalse(refused.problems.isEmpty)
    }
}

/// Back returns to the line that was at the top of the reader (idea 65), on both devices: the
/// text view reports its top line; each Back entry keeps it; Back asks the reader to scroll there.
@MainActor
final class BackSpotTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
    }

    func makeModel() -> AppModel {
        // No reader tabs another class left (a book in front would name itself, not the chapter).
        for key in LibraryTabTests.keys { UserDefaults.standard.removeObject(forKey: key) }
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testBackKeepsAndReturnsToTheTopLine() {
        let model = makeModel()
        model.readerScrolled(to: .init(verse: 4, offset: 6))
        model.show(PassageRef(book: "Example", chapter: 2, verse: 1))
        XCTAssertEqual(model.backStack.last?.spot, .init(verse: 4, offset: 6))
        // With no words selected, Back's name says the verse it returns to.
        XCTAssertEqual(model.backStack.last?.label, "Example 1:4")
        // The new chapter's top line, reported as it's read, isn't the old one's.
        model.readerScrolled(to: .init(verse: 2, offset: 0))
        let token = model.bibleSpotToken
        model.goBack()
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertEqual(model.bibleSpot, .init(verse: 4, offset: 6))
        XCTAssertEqual(model.bibleSpotToken, token + 1)
    }

    func testASpotFromAnotherChapterOrTheTopIsntKept() {
        let model = makeModel()
        model.readerScrolled(to: .init(verse: 4, offset: 6))
        model.go(1)  // reading on: the text view hasn't measured chapter 2 yet
        model.selection = .init(start: 2, end: 2)
        model.jump(to: .init(book: "Example", chapter: 1))
        XCTAssertNil(model.backStack.last?.spot)
        XCTAssertEqual(model.backStack.last?.label, "Example 2:2", "the selection names it, as before")
        model.readerScrolled(to: nil)  // at the chapter's top
        model.jump(to: .init(book: "Example", chapter: 2))
        XCTAssertNil(model.backStack.last?.spot)
        XCTAssertEqual(model.backStack.last?.label, "Example 1")
        let token = model.bibleSpotToken
        model.goBack()
        XCTAssertEqual(model.bibleSpotToken, token, "no spot: the chapter opens at its top, or at the selection")
    }

    /// A spot is a verse and a place in it, so another layout of the chapter (another size, the
    /// Greek shown, a note's mark added) finds the same words again.
    func testASpotIsFoundAgainInAnotherLayout() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        let plain = model.layout(chapter, dark: false).layout
        let range = try XCTUnwrap(plain.verseRanges[4])
        let index = range.location + 5
        let spot = try XCTUnwrap(plain.spot(at: index))
        XCTAssertEqual(spot, .init(verse: 4, offset: 5))
        XCTAssertEqual(plain.index(of: spot), index)
        let size = model.fontSize
        model.fontSize = 30
        defer { model.fontSize = size }
        let larger = model.layout(chapter, dark: true).layout
        let found = try XCTUnwrap(larger.index(of: spot))
        XCTAssertEqual((larger.text.string as NSString).substring(with: NSRange(location: found, length: 4)),
                       (plain.text.string as NSString).substring(with: NSRange(location: index, length: 4)))
        // Past the verse's end, its end; a verse that isn't there, nothing.
        XCTAssertLessThan(try XCTUnwrap(plain.index(of: .init(verse: 4, offset: 9999))), NSMaxRange(range))
        XCTAssertNil(plain.index(of: .init(verse: 99, offset: 0)))
    }

    /// Beside Today the notes are the chapter's left in the reader: it's named, and one tap goes
    /// back to it (idea 67).
    func testTodayNamesTheChapterBesideIt() {
        let model = makeModel()
        model.go(1)
        model.showToday()
        XCTAssertEqual(model.readerPlaceName, "Example 2")
        model.leaveToday()
        XCTAssertFalse(model.showingToday)
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 2))
        XCTAssertEqual(model.column, .content)
    }
}

/// "Try one verse" (idea 5): offered, never forced; each step moves on once it's done.
@MainActor
final class WalkthroughTests: XCTestCase {
    func testStepsMoveOnAsTheyreDone() {
        var walk = Walkthrough()
        let here = AppModel.Location(book: "Romans", chapter: 8)
        walk.advance(.init(location: here, selected: nil))
        XCTAssertEqual(walk.step, .choose)
        walk.advance(.init(location: here, selected: 28))
        XCTAssertEqual(walk.step, .mark)
        XCTAssertEqual(walk.verseName, "Romans 8:28")
        // A note written before the colour counts when its turn comes.
        walk.advance(.init(location: here, selected: 28, marked: false, noted: true))
        XCTAssertEqual(walk.step, .mark)
        walk.advance(.init(location: here, selected: 28, marked: true, noted: true))
        XCTAssertEqual(walk.step, .related)
        walk.skip()
        XCTAssertEqual(walk.step, .commentary)
        walk.advance(.init(location: here, selected: nil, commentaryOpen: true))
        XCTAssertEqual(walk.step, .respond)
        walk.skip()
        XCTAssertEqual(walk.step, .practice)
        walk.skip()
        XCTAssertEqual(walk.step, .done)
        // Each step says whether it writes to the study.
        XCTAssertEqual(Walkthrough(step: .mark).words(mac: true).writes, true)
        XCTAssertEqual(Walkthrough(step: .note).words(mac: false).writes, true)
        XCTAssertEqual(Walkthrough(step: .related).words(mac: false).writes, false)
        XCTAssertTrue(Walkthrough(step: .choose).words(mac: false).text.contains("tap its number"))
        XCTAssertTrue(Walkthrough(step: .choose).words(mac: true).text.contains("click its number"))
    }

    func testAWalkThroughTheApp() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let open = model.besideOpen
        defer { model.besideOpen = open }
        model.besideOpen = false
        // A colour already on the verse before the walk began doesn't count.
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        _ = try model.actions.highlight(StudyActions.anchor(in: chapter, start: 2, end: 2), color: "gold")
        model.startWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .choose)
        model.selectVerse(2, extend: false)
        model.advanceWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .mark)
        model.advanceWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .mark, "the older colour isn't this step's")
        _ = try model.actions.highlight(StudyActions.anchor(in: chapter, start: 2, end: 2), color: "blue")
        model.changed()
        model.advanceWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .note)
        _ = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 4, end: 4), body: "Another verse's")
        model.advanceWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .note, "a note on another verse isn't on the chosen one")
        _ = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 2, end: 2), body: "Grace")
        model.advanceWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .related)
        model.walkthroughSawPeek()
        XCTAssertEqual(model.walkthrough?.step, .commentary)
        model.besideOpen = true
        model.advanceWalkthrough()
        XCTAssertEqual(model.walkthrough?.step, .respond)
        model.skipWalkthroughStep()
        XCTAssertEqual(model.walkthrough?.step, .practice)
        model.skipWalkthroughStep()
        XCTAssertEqual(model.walkthrough?.step, .done)
        model.endWalkthrough()
        XCTAssertNil(model.walkthrough)
    }

    /// The front door (which took over the offer of Try one verse, lane w1-frontdoor) is offered only
    /// to a new study: a study in use counts every tip seen, this one with them.
    func testTheOfferIsQuietForAStudyInUse() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let hints = Hints(defaults: defaults)
        hints.settle(established: true)
        XCTAssertFalse(hints.shows(.frontDoor))
        XCTAssertTrue(Hints(defaults: nil, showing: [.frontDoor]).asked.contains(.frontDoor))
        XCTAssertTrue(Hints(defaults: defaults).asked.isEmpty, "the real preferences never force a tip")
    }
}
