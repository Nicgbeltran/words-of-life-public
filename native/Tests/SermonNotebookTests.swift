import SwiftData
import XCTest

/// The sermon page as a notebook (docs/redesign.md › "The iPad in church", Model/SermonTabs.swift):
/// the time beside each point, the counts beside the tabs, and End sermon.
@MainActor
final class SermonNotebookTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var model: AppModel!
    /// The made-up library with a translation to compare, for the tests that need one.
    var translations: OpenLibraryTests?
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "wol-sermon-notebook-\(UUID().uuidString)")!
        model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    override func tearDown() async throws {
        try? translations?.tearDownWithError()
        translations = nil
    }

    func testListeningMomentFormatting() {
        XCTAssertEqual(ListeningMoments.time(0), "0:00")
        XCTAssertEqual(ListeningMoments.time(252.9), "4:12")
        XCTAssertEqual(ListeningMoments.time(3723), "1:02:03")
    }

    /// The tabs' counts: main points in every part, open questions (a typed "?" line; an answered
    /// one isn't counted), open typed prayers (an answered one isn't counted).
    func testTheTabsCounts() throws {
        let sermon = try actions.startSermon(title: "Held by God", heldOn: model.today)
        XCTAssertEqual(actions.sermonTabCounts(sermon), SermonTabCounts())
        try actions.addPage(to: sermon, body: "God works all things together for good", kind: "point")
        try actions.addPage(to: sermon, body: "Nothing can separate us", kind: "point")
        try actions.addPage(to: sermon, body: "Later: the golden chain", part: "study", kind: "point")
        try actions.addPage(to: sermon, body: "Typed during the sermon\n? Comfort now, or only in the end?\nPrayer: for the church\nAnswered: for rain")
        let asked = try actions.addPage(to: sermon, body: "? Who are the called", part: "discussion")
        var counts = actions.sermonTabCounts(sermon)
        XCTAssertEqual(counts.points, 3)
        XCTAssertEqual(counts.questions, 2)
        XCTAssertEqual(counts.prayers, 1)
        XCTAssertNil(counts.count(.text), "Text has no count")
        XCTAssertEqual(counts.count(.points), 3)

        // Answering one takes it off the count; it stays in the sermon's list as answered.
        let question = try XCTUnwrap(actions.questions(of: asked).first)
        try actions.answer(question, text: "Those He foreknew")
        counts = actions.sermonTabCounts(sermon)
        XCTAssertEqual(counts.questions, 1)
        XCTAssertEqual(actions.questions(of: sermon, purpose: .question).count, 2)
    }

    /// End sermon: the ink saved first by the box, then the sermon is done with (no longer the one
    /// you're in), its saved page closes, nothing is lost, and the Sermon button starts the next.
    func testEndSermon() throws {
        model.sermonButton()
        let sermon = try XCTUnwrap(model.currentSermon)
        // Not while the box is open: it saves its page first.
        model.endSermon()
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        let ink = DrawingData(height: 300, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [60, 20, 0.5]])])
        XCTAssertTrue(model.keepLeafDrawing(ink, close: true), model.problem ?? "")
        // Done keeps him in the sermon.
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertNil(model.editing, "the page's context went with the box")
        model.endSermon()
        XCTAssertNil(model.currentSermon, "still the sermon you're in")
        XCTAssertNil(model.editing)
        XCTAssertEqual(model.sermonSession.endCard?.sermonUID, sermon.uid, "the end card says it's kept (lane w1-launch-sermon)")
        XCTAssertEqual(actions.sermonPieces(sermon.uid).count, 1, "its writing is kept")
        XCTAssertNil(model.sermonScrollUID)

        // Words not yet saved on a page of it stay open to be saved.
        model.openSermon(sermon.uid)
        model.addSermonPage(part: "study")
        model.editorText = "Not saved yet"
        model.endSermon()
        XCTAssertNil(model.currentSermon)
        XCTAssertNotNil(model.editing, "unsaved words were closed")
        model.editing = nil

        // The Sermon button starts the next sermon rather than going back to this one.
        model.sermonButton()
        XCTAssertNotEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertNotEqual(model.drawing?.sermonUID, sermon.uid, "an ended sermon isn't gone back to")
        XCTAssertEqual(actions.sermons().count, 2)
    }

    // MARK: End sermon and the speaker's translation (lane old-findings)

    /// A sermon read from the made-up KJV, entered as its page does, in a model whose library has
    /// that translation to compare (the test's first call makes it).
    private func sermonReadFromKJV() throws -> SermonSession {
        if translations == nil {
            let fixture = OpenLibraryTests()
            try fixture.setUpWithError()
            translations = fixture
            model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             openLibrary: OpenLibrary(folder: fixture.folder))
            model.location = .init(book: "Example", chapter: 1)
        }
        let sermon = try actions.startSermon(title: "Held by God", heldOn: model.today, speakerReads: "KJV")
        model.openSermon(sermon.uid)
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertEqual(model.speakerTranslation(sermon)?.id, "KJV")
        return sermon
    }

    /// Compare put the speaker's translation under each verse: End sermon takes it off again, and
    /// says so. It stayed there after the sermon (the recheck of 2026-11-09).
    func testEndSermonTurnsOffTheTranslationCompareTurnedOn() throws {
        let sermon = try sermonReadFromKJV()
        model.compareSpeakerTranslation(sermon)
        XCTAssertEqual(model.readerOptions.parallel, "KJV")
        model.endSermon()
        XCTAssertNil(model.currentSermon)
        XCTAssertEqual(model.readerOptions.parallel, "", "the speaker's translation stayed under each verse")
        // Said on the end card since lane w1-launch-sermon, not in a passing message.
        XCTAssertEqual(model.sermonSession.endCard?.compared, "KJV is no longer under each verse")
        XCTAssertEqual(model.sermonSession.endCard?.sermonUID, sermon.uid)
    }

    /// Under each verse as he set it in Reader options before the sermon, the speaker's own
    /// translation even, is his setting: End sermon leaves it, and says nothing of it.
    func testEndSermonLeavesHisOwnUnderEachVerse() throws {
        let sermon = try sermonReadFromKJV()
        model.closeSermon()
        model.readerOptions.parallel = "KJV"
        model.openSermon(sermon.uid)
        model.endSermon()
        XCTAssertNil(model.currentSermon)
        XCTAssertEqual(model.readerOptions.parallel, "KJV")
        XCTAssertEqual(model.sermonSession.endCard?.sermonUID, sermon.uid)
        XCTAssertNil(model.sermonSession.endCard?.compared)
    }

    /// Changed by hand after Compare turned it on: what he chose stays. So does his own choice
    /// after Compare was turned off again in the sermon.
    func testEndSermonLeavesAChangeByHandAfterCompare() throws {
        var sermon = try sermonReadFromKJV()
        model.compareSpeakerTranslation(sermon)
        model.readerOptions.parallel = "LXX"
        model.endSermon()
        XCTAssertEqual(model.readerOptions.parallel, "LXX")
        XCTAssertNil(model.sermonSession.endCard?.compared, "nothing taken off, nothing said")

        model.readerOptions.parallel = ""
        sermon = try sermonReadFromKJV()
        model.compareSpeakerTranslation(sermon)
        model.compareSpeakerTranslation(sermon)
        XCTAssertEqual(model.readerOptions.parallel, "", "Compare again turns it off")
        model.readerOptions.parallel = "KJV"
        model.endSermon()
        XCTAssertEqual(model.readerOptions.parallel, "KJV")

        // Another sermon's Compare isn't this one's: ending this one leaves it.
        model.readerOptions.parallel = ""
        let first = try sermonReadFromKJV()
        model.compareSpeakerTranslation(first)
        model.closeSermon()
        _ = try sermonReadFromKJV()
        model.endSermon()
        XCTAssertEqual(model.readerOptions.parallel, "KJV")
    }
}
