import SwiftData
import XCTest

/// Lane speed-audit-5 (2026-11-07): what the leaf cache keeps through and drops at a save.
/// A patched save (a page's own announced writing) clears what's worked out across every place;
/// each handwritten question's region is kept with the cache; a brand-new sermon's own save keeps it.
@MainActor final class SpeedAuditFiveTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-5-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }
    private var cache: LeafMigrationCache { LeafMigrationCache.of(context) }
    private func piece(_ uid: String, place: String) throws -> WritingPiece {
        WritingPiece(uid: uid, placeKind: "leaf", placeUID: place, anchor: try anchor(), space: "drawing-1000",
                     elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 30, 0.7]]),
                                                    kind: "stroke", id: uid + "/0")],
                     replaces: [:], sourceRecordUID: "test/" + uid, device: "Test")
    }

    /// A page's own announced writing is patched in, not dropped: the sermon marks' visible set and the
    /// question regions, worked out across every place, go with it (lane 4 kept the set, so a sermon
    /// page's new strokes showed no mark on the chapter until the next drop).
    func testAPatchedSaveClearsWhatsWorkedOutAcrossPlaces() throws {
        _ = cache
        cache.sermonVisible = ["sentinel"]
        cache.flagRegions["sentinel"] = .some(.zero)
        let patched = count("leafCachePatched")
        context.insert(try piece("speed-5-a", place: "leaf-a"))
        actions.announceWritingSave(place: "leaf-a")
        try context.save()
        XCTAssertEqual(count("leafCachePatched"), patched + 1, "the place's own writing: patched")
        XCTAssertNil(cache.sermonVisible, "the visible set across places goes with a patch")
        XCTAssertTrue(cache.flagRegions.isEmpty, "and the question regions")
    }

    /// A brand-new sermon's own save keeps the cache; one that holds anything else the cache reads
    /// drops it as before.
    func testANewSermonsOwnSaveKeepsTheCache() throws {
        _ = cache
        cache.sermonVisible = ["sentinel"]
        let kept = count("leafCacheKeptThroughNewSermon")
        let sermon = try actions.startSermon(title: "A new sermon")
        XCTAssertEqual(count("leafCacheKeptThroughNewSermon"), kept + 1)
        XCTAssertEqual(cache.sermonVisible, ["sentinel"], "nothing the caches show changed")
        XCTAssertNil(cache.announcedSermon, "the announcement is spent by its save")
        // Announced, but the save holds a note too: dropped.
        let other = SermonSession(title: "Another")
        context.insert(other)
        context.insert(Note(uid: "speed-5-note", anchor: try anchor()))
        cache.announceNewSermon(other)
        try context.save()
        XCTAssertNil(cache.sermonVisible, "a note in the same save: dropped as before")
        XCTAssertEqual(count("leafCacheKeptThroughNewSermon"), kept + 1)
        // Not announced (an edit of a sermon): dropped.
        cache.sermonVisible = ["sentinel"]
        try actions.editSermon(sermon, title: "Renamed")
        XCTAssertNil(cache.sermonVisible, "a sermon changed, not new: dropped")
    }

    /// The Sermon button's start: the sermon inserted already begun, so opening its box saves nothing
    /// more and the leaf cache is kept (the tour found `startSermonScroll`'s second save dropping it).
    func testTheSermonButtonsStartKeepsTheCache() throws {
        _ = cache
        cache.sermonVisible = ["sentinel"]
        let sermon = try XCTUnwrap(model.startNewSermon(title: "From the button"))
        XCTAssertNotNil(sermon.startedAt, "begun on the scroll in its first save")
        XCTAssertEqual(cache.sermonVisible, ["sentinel"], "the box opened without dropping the cache")
    }

    /// An announcement left by a save that never happened keeps nothing: a later save inserting one
    /// other sermon (an import bringing a sermon whose pages came before it) drops the cache.
    func testAnAnnouncementMatchesOnlyItsOwnSermon() throws {
        _ = cache
        cache.announceNewSermon(SermonSession(title: "Never saved"))
        cache.sermonVisible = ["sentinel"]
        context.insert(SermonSession(title: "Arrived late"))
        try context.save()
        XCTAssertNil(cache.sermonVisible, "another sermon's row: dropped")
        XCTAssertNil(cache.announcedSermon)
    }

    /// The arrivals check after a kept new-sermon save: a lone sermon moves none of the rows it counts,
    /// so the store's notice of the save doesn't read as writing arriving.
    func testTheArrivalsCheckKeepsTheCacheAfterANewSermon() throws {
        _ = cache.index(actions)  // the counts taken
        cache.sermonVisible = ["sentinel"]
        _ = try actions.startSermon(title: "Counted")
        cache.checkArrivalsForTests()
        _ = LeafMigrationCache.of(context)  // the check runs at the next read
        XCTAssertEqual(cache.sermonVisible, ["sentinel"], "no writing arrived")
    }

    /// Each handwritten question's region is worked out once per life of the leaf cache: a scan again
    /// (Today's lists after a typed note's save) reads it kept; a save of the writing works it out again.
    func testAQuestionsRegionIsKeptWithTheLeafCache() throws {
        let leafUID = "speed-5-leaf"
        let leaf = WritingLeaf(uid: leafUID, anchor: try anchor())
        context.insert(leaf)
        try context.save()
        let flag = QuestionFlag(); flag.leafUID = leafUID; flag.pageUID = "page"; flag.kind = "ink"
        let was = count("flagRegionsWorkedOut")
        let first = actions.leafFlagRegion(flag, leaf: leaf, pieces: [])
        XCTAssertEqual(count("flagRegionsWorkedOut"), was + 1)
        XCTAssertEqual(actions.leafFlagRegion(flag, leaf: leaf, pieces: []), first)
        XCTAssertEqual(count("flagRegionsWorkedOut"), was + 1, "kept, a nil region too")
        context.insert(try piece("speed-5-b", place: "elsewhere"))
        try context.save()
        _ = actions.leafFlagRegion(flag, leaf: leaf, pieces: [])
        XCTAssertEqual(count("flagRegionsWorkedOut"), was + 2, "a save of the writing works it out again")
    }

    /// The archive's snapshot waits for a pause in his reading, after the quiet moment's warm-up, so it
    /// doesn't land on his next tap (it did at two seconds).
    func testTheArchiveWaitsForAPauseAfterTheWarmUp() {
        XCTAssertGreaterThan(AppModel.archiveIdle, TimeInterval(AppModel.warmIdle))
        XCTAssertLessThan(AppModel.archiveIdle, 60, "the minute's cap still writes it")
    }
}
