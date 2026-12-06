import SwiftData
import XCTest

/// Lane margin-writing (the author, 2026-12-05: "writing on the side margin in the bible is super slow …
/// it auto puts this circular arrow … it would be at the top bar for all the chapter"): a stroke kept in
/// the margin checks no history, and Earlier Versions… for the page lists its places from the top bar.
@MainActor
final class MarginWritingTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let lineEms = 1.52

    func line(_ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, y, 0.5], [160, y + 4, 0.5]])
    }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-margin-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
        model.strokeOps.hold = 0
    }

    override func tearDown() async throws {
        if let observer = model?.localSaveObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = model?.localWillSaveObserver { NotificationCenter.default.removeObserver(observer) }
        model = nil
        container = nil
    }

    /// A section written twice has an earlier version: what put the ↺ at its corner.
    private func writtenTwice(start: Int, end: Int? = nil, title: String = "", side: PageWritings.Side = .right) throws -> PageWriting {
        let section = try actions.addSection(book: "Example", chapter: 1, start: start, end: end ?? start, title: title, height: 100, noteUID: nil, side: side)
        try actions.write(section, strokes: [line(8)], height: 100)
        try actions.write(section, strokes: [line(8), line(30)], height: 100)
        return section
    }

    // MARK: A stroke kept in the margin

    /// The old code asked, after every stroke kept, which of the page's places have an earlier
    /// version (two fetches and the leaves' index), only to decide whether to show the corner ↺.
    func testAStrokeKeptInTheMarginChecksNoHistory() throws {
        let section = try writtenTwice(start: 2)
        let chapter = try XCTUnwrap(model.chapter)
        _ = model.textInputs(chapter, fontSize: 20)
        let checks = ReaderWork.count(of: "historyPlaceChecks")
        model.strokeOps.add(StrokeOp(target: .writing(uid: section.uid), change: .add([line(52)]), lineEms: lineEms))
        model.strokeOps.drain()
        _ = model.textInputs(chapter, fontSize: 20)
        let block = try XCTUnwrap(model.pageWritingBlocks().first { $0.uid == section.uid })
        XCTAssertEqual(PageWritings.strokes(block.drawing).count, 3, "the stroke shows on the page")
        XCTAssertEqual(ReaderWork.count(of: "historyPlaceChecks") - checks, 0, "no history check for a stroke kept")
    }

    /// Opening the chapter checks none either: the list does, when he opens it.
    func testThePageChecksHistoryOnlyWhenTheListOpens() throws {
        _ = try writtenTwice(start: 2)
        let chapter = try XCTUnwrap(model.chapter)
        let checks = ReaderWork.count(of: "historyPlaceChecks")
        _ = model.textInputs(chapter, fontSize: 20)
        XCTAssertEqual(ReaderWork.count(of: "historyPlaceChecks") - checks, 0)
        model.openPageVersions()
        XCTAssertEqual(ReaderWork.count(of: "historyPlaceChecks") - checks, 1)
    }

    // MARK: The page's list

    func testTheListNamesEveryPlaceWithAnEarlierVersionAndNoneWithout() throws {
        let right = try writtenTwice(start: 2, end: 3, title: "Faith")
        let left = try writtenTwice(start: 2, side: .left)
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 1, end: 1, lines: 4, lineEms: lineEms)
        try actions.write(room, strokes: [line(8)], height: room.height)
        try actions.write(room, strokes: [line(8), line(30)], height: room.height)
        // Written once: nothing earlier, so not listed.
        let once = try actions.addSection(book: "Example", chapter: 1, start: 3, end: 3, height: 100, noteUID: nil)
        try actions.write(once, strokes: [line(8)], height: 100)

        let places = try XCTUnwrap(model.pagePlacesWithEarlier())
        XCTAssertEqual(places.heading, "Example 1")
        XCTAssertEqual(Set(places.rows.map(\.id)), [right.uid, left.uid, room.uid])
        XCTAssertEqual(places.rows.first?.id, room.uid, "page order: the room under verse 1 first")
        XCTAssertTrue(places.rows.contains { $0.title == "Right margin beside verses 2–3 · Faith" }, "\(places.rows.map(\.title))")
        XCTAssertTrue(places.rows.contains { $0.title == "Left margin beside verse 2" }, "\(places.rows.map(\.title))")
        XCTAssertTrue(places.rows.contains { $0.title == "Room under verse 1" }, "\(places.rows.map(\.title))")
    }

    func testAFoldedSectionIsListedToo() throws {
        let section = try writtenTwice(start: 2)
        section.folded = true
        try container.mainContext.save()
        XCTAssertEqual(model.pagePlacesWithEarlier()?.rows.map(\.id), [section.uid])
    }

    func testTheRowsWords() {
        typealias P = HistoryPagePlaces
        XCTAssertEqual(P.title(.margin, side: .right, start: 14, end: 17, heading: "", unit: "verse", unplaced: false), "Right margin beside verses 14–17")
        XCTAssertEqual(P.title(.margin, side: .left, start: 14, end: 14, heading: " Faith ", unit: "verse", unplaced: false), "Left margin beside verse 14 · Faith")
        XCTAssertEqual(P.title(.room, side: .right, start: 4, end: 5, heading: "", unit: "verse", unplaced: false), "Room under verse 5")
        XCTAssertEqual(P.title(.margin, side: .right, start: 12, end: 12, heading: "", unit: "paragraph", unplaced: false), "Right margin beside paragraph 12")
        XCTAssertEqual(P.title(.room, side: .right, start: 9, end: 9, heading: "", unit: "paragraph", unplaced: true), "Room · its paragraph changed")
        XCTAssertEqual(P.leafTitle(after: 9, name: "Sunday", unit: "verse", unplaced: false), "Leaf after verse 9 · Sunday")
        XCTAssertEqual(P.leafTitle(after: 9, name: "", unit: "verse", unplaced: false), "Leaf after verse 9")
    }

    // MARK: Opening it

    func testTheRowOpensTheListAndAPlacesVersionsAreItsSecondLevel() throws {
        let section = try writtenTwice(start: 2)
        XCTAssertTrue(model.pageVersionsOffered)
        model.openPageVersions()
        XCTAssertEqual(model.historyTarget?.kind, "page")
        XCTAssertEqual(model.historyPlaces?.rows.map(\.id), [section.uid])
        // The place's own versions are what the corner opened: the same moments.
        XCTAssertGreaterThan(History.placeMoments(model.historyData, place: section.uid).count, 1)
    }

    /// What is written and not yet kept is kept before the list is made, as the corner's tap did.
    func testPendingWritingIsKeptBeforeTheListIsMade() throws {
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 100, noteUID: nil)
        try actions.write(section, strokes: [line(8)], height: 100)
        XCTAssertEqual(model.pagePlacesWithEarlier()?.rows.count, 0)
        model.strokeOps.hold = 60
        model.strokeOps.add(StrokeOp(target: .writing(uid: section.uid), change: .add([line(30)]), lineEms: lineEms))
        model.openPageVersions()
        XCTAssertEqual(model.historyPlaces?.rows.map(\.id), [section.uid], "the waiting stroke was kept first, so the section has its earlier version")
    }

    func testNoListInReadFreshOrOnAPastDate() throws {
        _ = try writtenTwice(start: 2)
        model.showHistoryMode(.fresh)
        XCTAssertTrue(model.historyIsFresh)
        XCTAssertFalse(model.pageVersionsOffered)
        model.openPageVersions()
        XCTAssertNil(model.historyTarget, "no corner showed while reading fresh; the row does nothing either")
        XCTAssertFalse(model.frontPageVersionsOffered, "the View menu's follows the Bible's page when no book is in front")
    }
}
