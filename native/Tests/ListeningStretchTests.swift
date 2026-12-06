import SwiftData
import XCTest

/// W2-10 part 2 (decision 175): each stretch of a sermon's writing plays from its moment.
@MainActor final class ListeningStretchTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let zero = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
            defaults: UserDefaults(suiteName: "wol-listen-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }
    override func tearDown() async throws { model = nil; container = nil }

    func anchor(_ verse: Int = 1) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }
    let stroke = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[70, 40, 0.5], [120, 80, 0.7]])

    /// A sermon started at `zero` on the scroll, with a drop at `drop` seconds and writing under it.
    func sermonWithStretch(started: Bool = true, drop: Double = 60, written: Double = 90) throws -> (SermonSession, WritingPiece) {
        let sermon = try actions.startSermon()
        if started { try actions.startSermonScroll(sermon, at: zero) }
        let piece = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 1), anchor: anchor())
        piece.createdAt = zero.addingTimeInterval(drop)
        try write(sermon, under: piece.uid, at: written)
        return (sermon, piece)
    }
    func write(_ sermon: SermonSession, under drop: String, at seconds: Double, verse: Int = 1) throws {
        let leaf = try actions.writeSermonLeaf(sermon, drop: drop, anchor: anchor(verse), stroke: stroke)
        for piece in actions.writingPieces(place: leaf.uid) where piece.createdAt > zero.addingTimeInterval(100_000) {
            piece.createdAt = zero.addingTimeInterval(seconds)
        }
    }
    @discardableResult func record(_ sermon: SermonSession, startsAt: Double = 300) throws -> SermonRecording {
        try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///synthetic.mp3", startsAt: startsAt))
    }

    func testStretchMomentIsFirstWritingSinceTheStartPlusStartsAt() throws {
        let (sermon, drop) = try sermonWithStretch(written: 90)
        try write(sermon, under: drop.uid, at: 150)
        try record(sermon, startsAt: 300)
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[drop.uid], 390)
    }

    func testWritingWhilePlayingTakesThePlayingPositionAtItsRate() throws {
        let (sermon, drop) = try sermonWithStretch(written: 90)
        let row = try record(sermon, startsAt: 300)
        let source = try XCTUnwrap(SermonRecordings.sourceUID(row))
        let start = try actions.startListening(sessionUID: sermon.uid, recordingUID: source, seconds: 1000, rate: 1.5, at: zero.addingTimeInterval(80))
        try actions.endListening(startUID: start.uid, seconds: 1030, at: zero.addingTimeInterval(100))
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[drop.uid], 1015)
    }

    func testOpenSpanRunsToLastWritingAndStopsAtTheNextPlay() throws {
        let (sermon, a) = try sermonWithStretch(written: 90)
        let b = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: anchor(2))
        b.createdAt = zero.addingTimeInterval(200)
        try write(sermon, under: b.uid, at: 210, verse: 2)
        let row = try record(sermon, startsAt: 300)
        let source = try XCTUnwrap(SermonRecordings.sourceUID(row))
        let start = try actions.startListening(sessionUID: sermon.uid, recordingUID: source, seconds: 500, rate: 1, at: zero.addingTimeInterval(80))
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[a.uid], 510)
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[b.uid], 630, "a crashed span runs to the last writing")
        let other = try actions.startSermon(), otherRow = try record(other)
        try actions.startListening(sessionUID: other.uid, recordingUID: XCTUnwrap(SermonRecordings.sourceUID(otherRow)), seconds: 0, rate: 1, at: zero.addingTimeInterval(150))
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[b.uid], 510, "stopped at the next play: the start time's moment")
    }

    func testNoRecordingOrRemovedRecordingOffersNothingAndRestoreBringsItBack() throws {
        let (sermon, drop) = try sermonWithStretch()
        XCTAssertTrue(actions.listeningStretches(sermon).byStretch.isEmpty)
        try record(sermon)
        try actions.removeRecording(sermon)
        XCTAssertTrue(actions.listeningStretches(sermon).byStretch.isEmpty)
        try actions.restoreRecording(sermon)
        XCTAssertNotNil(actions.listeningStretches(sermon).byStretch[drop.uid])
    }

    func testSermonBeforeN4WithoutPlayingGetsNoMoments() throws {
        let (sermon, drop) = try sermonWithStretch(started: false)
        try record(sermon)
        XCTAssertNil(sermon.startedAt)
        XCTAssertNil(actions.listeningStretches(sermon).byStretch[drop.uid])
    }

    /// Review P1-2: opening an old sermon's scroll today sets `startedAt` then; its earlier writing
    /// (and pages moved in with their old dates) keeps it from making up moments.
    func testOldSermonOpenedLaterGetsNoMomentsFromItsLateStart() throws {
        let (sermon, drop) = try sermonWithStretch(started: false)
        try record(sermon)
        try actions.startSermonScroll(sermon, at: zero.addingTimeInterval(10_000))
        XCTAssertTrue(actions.listeningStretches(sermon).byStretch.isEmpty, "\(actions.listeningStretches(sermon).byStretch)")
        XCTAssertNil(actions.listeningStretches(sermon).byStretch[drop.uid])
    }

    /// Two devices opening the scroll at once: CloudKit keeps the later `startedAt`, and writing a
    /// minute before it still counts from N4's start (the earlier of the two).
    func testWritingJustBeforeARacedStartStillCountsFromTheEarlierStart() throws {
        let (sermon, drop) = try sermonWithStretch(started: false, drop: 30, written: 40)
        try actions.startSermonScroll(sermon, at: zero.addingTimeInterval(100))
        try record(sermon, startsAt: 300)
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[drop.uid], 300, "the earliest writing is the start")
    }

    /// A moved page's marker (no elements, its old note's date) is no one's writing.
    func testAnEmptyMarkerPieceIsNotWriting() throws {
        let (sermon, drop) = try sermonWithStretch(written: 90)
        let marker = WritingPiece(placeKind: "leaf", placeUID: "leaf/marker", anchor: try anchor(), space: "drawing-1000", elements: [],
                                  sourceRecordUID: "leaf-moved/old-note", createdAt: zero.addingTimeInterval(-50_000), device: "")
        marker.sessionUID = sermon.uid; marker.pageUID = drop.uid; actions.context.insert(marker)
        try record(sermon, startsAt: 300)
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[drop.uid], 390)
    }

    func testMomentPastAKnownLengthIsDropped() throws {
        let (sermon, drop) = try sermonWithStretch(written: 90)
        try record(sermon, startsAt: 300)
        XCTAssertEqual(actions.listeningStretches(sermon, length: 400).byStretch[drop.uid], 390)
        XCTAssertNil(actions.listeningStretches(sermon, length: 380).byStretch[drop.uid])
    }

    func testPrintedVerseAloneHasNoMomentButInkOnItsWordsDoes() throws {
        let sermon = try actions.startSermon()
        try actions.startSermonScroll(sermon, at: zero)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: anchor(2))
        drop.createdAt = zero.addingTimeInterval(60)
        try record(sermon, startsAt: 0)
        XCTAssertTrue(actions.listeningStretches(sermon).byStretch.isEmpty, "a typed verse never makes a moment, in its stretch or the opening one")
        let ink = try actions.writeSermonInk(sermon, drop: drop.uid, anchor: anchor(2),
            strokes: [InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]])])
        for piece in actions.writingPieces(place: ink.uid) { piece.createdAt = zero.addingTimeInterval(75) }
        XCTAssertEqual(actions.listeningStretches(sermon).byStretch[drop.uid], 75)
    }

    func testContinuationPageAndSermonMarkResolveToTheirStretch() throws {
        let sermon = try actions.startSermon(), a = try anchor(2)
        try actions.startSermonScroll(sermon, at: zero)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: a)
        drop.createdAt = zero.addingTimeInterval(10)
        let leaf = try actions.writeSermonLeaf(sermon, drop: drop.uid, anchor: a,
            stroke: .init(tool: "pen", color: "ink", size: 4, points: [[70, 5990, 0.5], [80, 6010, 0.7]]))
        for piece in actions.writingPieces(place: leaf.uid) { piece.createdAt = zero.addingTimeInterval(40) }
        let child = try XCTUnwrap(actions.leafPageGeometries(leaf).first { $0.value.continuationOf == drop.uid }?.key)
        try record(sermon, startsAt: 100)
        let moments = actions.listeningStretches(sermon)
        XCTAssertEqual(moments.moment(page: child), 140)
        XCTAssertEqual(moments.moment(page: drop.uid), 140)
        let marks = actions.sermonMarkBlocks(book: "Example", chapter: 1)
        XCTAssertFalse(marks.isEmpty)
        for mark in marks { XCTAssertEqual(mark.listenSeconds, 140, mark.sermonPageUID ?? "") }
    }

    func testTwoStretchesKeepTheirOwnMomentsInScrollOrder() throws {
        let (sermon, a) = try sermonWithStretch(drop: 60, written: 90)
        let b = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: anchor(2))
        b.createdAt = zero.addingTimeInterval(400)
        try write(sermon, under: b.uid, at: 420, verse: 2)
        try record(sermon, startsAt: 0)
        let moments = actions.listeningStretches(sermon)
        XCTAssertEqual(actions.sermonStretches(sermon).compactMap { moments.byStretch[$0.uid] }, [90, 420])
        XCTAssertEqual(moments.byStretch[a.uid], 90)
    }

    func testScrollLayoutPutsOneListenRowAboveEachStretchWithAMoment() throws {
        let (sermon, a) = try sermonWithStretch(drop: 60, written: 90)
        let b = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: anchor(2))
        b.createdAt = zero.addingTimeInterval(400)
        let plain = SermonScrollBoardLayout(); plain.prepare(model: model, sermon: sermon, width: 800, dark: false)
        XCTAssertTrue(plain.listens.isEmpty, "no recording: nothing offered")
        try record(sermon, startsAt: 0)
        let layout = SermonScrollBoardLayout(); layout.prepare(model: model, sermon: sermon, width: 800, dark: false)
        XCTAssertEqual(layout.listens.map(\.stretch), [a.uid, b.uid], "a row for every stretch while there's a recording")
        XCTAssertEqual(layout.listens.filter { $0.seconds != nil }.map(\.stretch), [a.uid], "the stretch with no writing has no ▶︎")
        let row = try XCTUnwrap(layout.listens.first { $0.stretch == a.uid })
        let head = try XCTUnwrap(layout.blocks.first { $0.page == a.uid })
        XCTAssertEqual(row.frame.maxY, head.frame.minY, accuracy: 0.5, "right above its stretch's head")
        XCTAssertNil(layout.target(CGPoint(x: row.frame.midX, y: row.frame.midY), model: model, session: sermon.uid), "no stroke begins on a ▶︎ row")
        XCTAssertEqual(layout.listenSeconds(at: CGPoint(x: row.frame.midX, y: row.frame.midY)), 90)
        XCTAssertEqual(layout.listenSeconds(at: CGPoint(x: head.frame.midX, y: head.frame.midY)), 90)
        XCTAssertEqual(layout.height, plain.height + 2 * SermonScrollBoardLayout.listenRow, accuracy: 0.5)
        // Writing in the second stretch gives it a ▶︎ without moving anything on the scroll.
        try write(sermon, under: b.uid, at: 420, verse: 2)
        let written = SermonScrollBoardLayout(); written.prepare(model: model, sermon: sermon, width: 800, dark: false)
        XCTAssertEqual(written.listens.map(\.frame), layout.listens.map(\.frame))
        XCTAssertEqual(written.listens.compactMap(\.seconds), [90, 420])
    }

    func testListenTitle() {
        XCTAssertEqual(ListeningMoments.listenTitle(754), "Listen from 12:34")
        XCTAssertEqual(ListeningMoments.listenTitle(3723), "Listen from 1:02:03")
    }
}
