import SwiftData
import XCTest

@MainActor
class N5TestCase: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        let source = exampleSource.replacingOccurrences(of: "> [!missing] Example 1:3 — Not present in source. ^v3",
                                                       with: "Example 1:3 — Synthetic third verse for meaning tests. ^v3")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-n5-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1); model.loadChapter()
    }
    func anchor(_ verse: Int = 2) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }
    func holy() throws -> MeaningVersion {
        try actions.useMeaningKey()
        return try XCTUnwrap(actions.meanings().first { $0.meaningUID == "meaning/holy" })
    }
}

@MainActor
final class MeaningVersionsTests: N5TestCase {
    func testBuiltInSeedContentIsFrozenAndNeverSeededByExport() throws {
        XCTAssertTrue(actions.meaningVersions().isEmpty)
        _ = try StudyExport.build(container.mainContext)
        XCTAssertTrue(actions.meaningVersions().isEmpty)
        try actions.useMeaningKey()
        let rows = actions.meanings()
        XCTAssertEqual(rows.map(\.uid), ["meaning/holy@1", "meaning/sin@1", "meaning/christ@1", "meaning/promise@1"])
        XCTAssertEqual(rows.map(\.name), ["Holy", "Sin", "Christ", "Promise"])
        XCTAssertEqual(rows.map(\.color), ["gold", "gray", "red", "green"])
        XCTAssertEqual(rows.map(\.order), [0, 1, 2, 3])
        for row in rows {
            XCTAssertEqual(row.uid, row.meaningUID + "@1"); XCTAssertNil(row.baseUID)
            XCTAssertEqual(row.mergeUIDsJSON, "[]"); XCTAssertEqual(row.style, "fill")
            XCTAssertFalse(row.removed); XCTAssertNil(row.fromPresetUID); XCTAssertEqual(row.device, "")
            XCTAssertEqual(row.createdAt.timeIntervalSince1970, 946_684_800)
        }
    }
    func testTwoDevicesSeedsReadAsOnePerUID() throws {
        for _ in 0..<2 { MeaningVersions.seeds().forEach(container.mainContext.insert) }
        XCTAssertEqual(actions.meanings().count, 4)
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertEqual((archive["meaning_versions"] as? [[String: Any]])?.count, 4)
    }
    func testCustomKeyDoesNotGainUnusedSeeds() throws {
        try actions.saveMeaning(name: "Mercy", color: "blue")
        try actions.useMeaningKey()
        XCTAssertEqual(actions.meanings().map(\.name), ["Mercy"])
    }
    func testConcurrentRenamesKeepBothHeadsAndNextEditMergesThem() throws {
        let seed = try holy(), at = Date.now
        let a = MeaningVersion(uid: "a", meaningUID: seed.meaningUID, baseUID: seed.uid, name: "Set apart", color: "gold", createdAt: at)
        let b = MeaningVersion(uid: "b", meaningUID: seed.meaningUID, baseUID: seed.uid, name: "Sacred", color: "gold", createdAt: at)
        container.mainContext.insert(a); container.mainContext.insert(b)
        XCTAssertEqual(MeaningVersions.heads(actions.meaningVersions().filter { $0.meaningUID == seed.meaningUID }).map(\.uid), ["b", "a"])
        let next = try actions.saveMeaning(identity: seed.meaningUID, name: "Holy", color: "gold")
        XCTAssertEqual(next.baseUID, "b"); XCTAssertEqual(next.merges, ["a"])
        XCTAssertEqual(actions.meaningVersions().filter { $0.meaningUID == seed.meaningUID }.count, 4)
    }
}
