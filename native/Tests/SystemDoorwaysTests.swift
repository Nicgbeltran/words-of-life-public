import SwiftData
import XCTest

/// Doorways from outside the app (lane System doorways; W1-70, W1-55, W1-56): wordsoflife://today,
/// …/note/<passage> and …/listen/<passage>, read by one parser, each ending in the reader, editor
/// or player that's already there.
final class StudyRoutesTests: XCTestCase {
    func route(_ text: String) -> StudyRoute? {
        StudyRoute.parse(URL(string: text)!, books: PassageURLTests.books)
    }

    func testEachLinksForms() {
        XCTAssertEqual(route("wordsoflife://today"), .today)
        XCTAssertEqual(route("WordsOfLife://Today/"), .today)
        XCTAssertEqual(route("wordsoflife://note/John.3.16"), .note(PassageRef(book: "John", chapter: 3, verse: 16)))
        XCTAssertEqual(route("wordsoflife://note/Rom%208:28-30"), .note(PassageRef(book: "Romans", chapter: 8, verse: 28, endVerse: 30)))
        XCTAssertEqual(route("wordsoflife://listen/Psalms.23"), .listen(PassageRef(book: "Psalms", chapter: 23)))
        // A verse narrows nothing: the recording is by chapter.
        XCTAssertEqual(route("wordsoflife://listen/Ps%2023:4"), .listen(PassageRef(book: "Psalms", chapter: 23)))
    }

    func testProblemsAreSaidAndOtherRoutesLeftAlone() {
        guard case .problem(let message)? = route("wordsoflife://listen") else { return XCTFail("no passage") }
        XCTAssertTrue(message.contains("names no passage") && message.contains("wordsoflife://listen/Psalms.23"), message)
        // A note with no passage is W2-08's (a thought before it has a passage), not this link's.
        guard case .problem(let bare)? = route("wordsoflife://note") else { return XCTFail("a note link names its passage") }
        XCTAssertTrue(bare.contains("wordsoflife://note/John.3.16"), bare)
        // Its example is this kind of link, never a passage link's.
        guard case .problem(let odd)? = route("wordsoflife://listen/flibbertigibbet") else { return XCTFail("not a passage") }
        XCTAssertFalse(odd.contains("wordsoflife://ref/"), odd)
        guard case .problem? = route("wordsoflife://note/Nowhere.1.1") else { return XCTFail("no such book") }
        guard case .problem? = route("wordsoflife://today/extra") else { return XCTFail("Today takes nothing after it") }
        XCTAssertNil(route("wordsoflife://prayer/open"))
        XCTAssertNil(route("wordsoflife://ref/John.3.16"))
        XCTAssertNil(route("https://today.example.com/"))
    }

    @MainActor func testTheShortcutsActionsLinksAreReadTheSameWay() {
        // As typed or spoken into Shortcuts or Siri.
        XCTAssertEqual(route(StudyIntentNavigation.url("listen", "Psalm 23").absoluteString), .listen(PassageRef(book: "Psalms", chapter: 23)))
        XCTAssertEqual(route(StudyIntentNavigation.url("note", " John 3:16 ").absoluteString), .note(PassageRef(book: "John", chapter: 3, verse: 16)))
        // As dictation writes it.
        XCTAssertEqual(route(StudyIntentNavigation.url("note", "John 3 16").absoluteString), .note(PassageRef(book: "John", chapter: 3, verse: 16)))
        XCTAssertEqual(route(StudyIntentNavigation.url("listen", "First Corinthians 13").absoluteString), .listen(PassageRef(book: "1 Corinthians", chapter: 13)))
    }

    func testLinksMadeReadBack() {
        XCTAssertEqual(StudyRoute.today.url.absoluteString, "wordsoflife://today")
        let note = StudyRoute.note(PassageRef(book: "1 Corinthians", chapter: 13, verse: 4, endVerse: 7))
        XCTAssertEqual(route(note.url.absoluteString), note)
        let listen = StudyRoute.listen(PassageRef(book: "Song of Solomon", chapter: 2))
        XCTAssertEqual(route(listen.url.absoluteString), listen)
    }
}

/// The links opened in a window: Today, a new note on the passage in the existing editor (never
/// over an unsaved one), the chapter read aloud through the player's hook.
@MainActor
final class StudyRouteOpeningTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var played: [String] = []
    var closed = 0

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2")
            .replacingOccurrences(of: "# Example 1", with: "# Example 2").replacingOccurrences(of: "Example 1:", with: "Example 2:")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        played = []
        closed = 0
        ListeningHooks.play = { [weak self] book, chapter in
            if chapter == 9 { return "The recording has no \(book) \(chapter)." }
            self?.played.append("\(book) \(chapter)")
            return nil
        }
        ListeningHooks.closed = { [weak self] in self?.closed += 1 }
    }

    override func tearDown() async throws {
        ListeningHooks.play = { _, _ in nil }
        ListeningHooks.closed = {}
    }

    func makeModel() -> AppModel {
        let empty = FileManager.default.temporaryDirectory.appending(path: "wol-routes-\(UUID().uuidString)", directoryHint: .isDirectory)
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             openLibrary: OpenLibrary(folder: empty))
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testTodayOpensToday() {
        let model = makeModel()
        XCTAssertFalse(model.showingToday)
        XCTAssertTrue(model.openStudyURL(URL(string: "wordsoflife://today")!))
        XCTAssertTrue(model.showingToday)
        // Not one of these: left to the prayer routes and passage links.
        XCTAssertFalse(model.openStudyURL(URL(string: "wordsoflife://prayer/open")!))
        XCTAssertFalse(model.openStudyURL(URL(string: "wordsoflife://ref/Example.1.1")!))
    }

    func testANoteLinkOpensTheEditorOnTheVerses() throws {
        let model = makeModel()
        model.showToday()
        XCTAssertTrue(model.openStudyURL(URL(string: "wordsoflife://note/Example.2.1-2")!))
        XCTAssertFalse(model.showingToday)
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 2))
        let editing = try XCTUnwrap(model.editing)
        XCTAssertEqual(editing.anchor.resource, "NASB95")
        XCTAssertEqual([editing.anchor.book, "\(editing.anchor.chapter)", "\(editing.anchor.start)", "\(editing.anchor.end)"],
                       ["Example", "2", "1", "2"])
        XCTAssertNil(editing.noteUID, "a new note, nothing saved")
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    func testANoteLinkKeepsTheOpenNotesWords() throws {
        // As Add note does (lane S2): the open note saves itself before another takes the editor.
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.noteOnSelection()
        var typed = try XCTUnwrap(model.editing)
        typed.body = "Words not saved yet."
        model.editing = typed
        model.openStudyURL(URL(string: "wordsoflife://note/Example.2.1")!)
        let notes = try container.mainContext.fetch(FetchDescriptor<Note>())
        XCTAssertEqual(notes.map { model.actions.body($0) }, ["Words not saved yet."], "the typed words are kept, on Example 1:1")
        XCTAssertEqual(notes.first?.chapter, 1)
        XCTAssertEqual(model.editing?.anchor.chapter, 2)
        XCTAssertEqual(model.editing?.body, "")
    }

    func testANoteLinkWaitsForTheDrawingBox() throws {
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.noteOnSelection()
        model.drawing = AppModel.DrawingRequest()
        model.openStudyURL(URL(string: "wordsoflife://note/Example.2.1")!)
        XCTAssertEqual(model.editing?.anchor.chapter, 1, "the drawing box writes into the open note: it stays")
        XCTAssertNotNil(model.problem)
    }

    func testAListenLinkPlaysTheChapterThroughThePlayer() {
        let model = makeModel()
        XCTAssertTrue(model.openStudyURL(URL(string: "wordsoflife://listen/Example.2.3")!))
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 2))
        XCTAssertTrue(model.listening)
        XCTAssertEqual(played, ["Example 2"])
        // A chapter the recording hasn't: said, and the player not opened for it.
        model.listening = false
        XCTAssertTrue(model.openStudyURL(URL(string: "wordsoflife://listen/Example.9")!))
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(played, ["Example 2"])
    }
}

/// Close stops the audio (W1-21, the author's pick D7): turning the player off pauses it, from any of
/// its buttons, through the hook the app sets at launch.
@MainActor
final class ListeningCloseTests: XCTestCase {
    func testTurningThePlayerOffPausesOnce() throws {
        var closed = 0
        ListeningHooks.closed = { closed += 1 }
        defer { ListeningHooks.closed = {} }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.listening = true
        XCTAssertEqual(closed, 0, "opening the player pauses nothing")
        model.listening = false
        XCTAssertEqual(closed, 1)
        model.listening = false
        XCTAssertEqual(closed, 1, "already closed")
    }
}

/// The player's sleep timer (W1-21): playback state only, a deadline or the chapter's end.
final class SleepTimerTests: XCTestCase {
    func testChoicesAndDeadlines() {
        XCTAssertEqual(SleepTimer.choices, [.minutes(5), .minutes(15), .minutes(30), .minutes(45), .minutes(60), .endOfChapter])
        let start = Date(timeIntervalSince1970: 1_000_000)
        let timer = SleepTimer(.minutes(15), from: start)
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(15 * 60))
        XCTAssertFalse(timer.isDue(at: start.addingTimeInterval(14 * 60)))
        XCTAssertTrue(timer.isDue(at: start.addingTimeInterval(15 * 60)))
        XCTAssertFalse(timer.endsWithChapter)
        let chapter = SleepTimer(.endOfChapter, from: start)
        XCTAssertNil(chapter.deadline)
        XCTAssertTrue(chapter.endsWithChapter)
        XCTAssertFalse(chapter.isDue(at: start.addingTimeInterval(10 * 3600)), "only the chapter's end stops it")
        XCTAssertEqual(SleepTimer.Choice.minutes(5).title, "5 Minutes")
        XCTAssertEqual(SleepTimer.Choice.endOfChapter.title, "End of Chapter")
    }
}

/// Data-safety review, pitch round: a note link while a commentary has words selected goes on the
/// Bible's verses the link names, never on the commentary's words (W1-86's class of slip).
extension ReaderFixesTests {
    func testANoteLinkTakesTheBiblesVersesNotACommentarysSelection() throws {
        let model = try makeModel()
        let darby = Reading.BookID(kind: .commentary, id: "darby-made-up")
        let session = BookSession(book: darby, page: .init(book: darby, key: "John", number: 3), shelf: model.shelf, linked: false)
        session.selection = .init(start: 1, end: 1)
        XCTAssertEqual(session.selectedAnchor()?.resource, "commentary:darby-made-up")
        model.surface = session
        XCTAssertTrue(model.openStudyURL(URL(string: "wordsoflife://note/Romans.5.2")!))
        let editing = try XCTUnwrap(model.editing)
        XCTAssertEqual(editing.anchor.resource, "NASB95")
        XCTAssertEqual([editing.anchor.book, "\(editing.anchor.chapter)", "\(editing.anchor.start)"], ["Romans", "5", "2"])
        XCTAssertNil(editing.highlightUID)
    }
}
