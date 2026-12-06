import SwiftData
import XCTest

/// Lane speed-audit-17 (2026-11-08): what the first frame no longer waits for. The writing's move starts once the
/// launch hold has ended, and still takes every record.
@MainActor final class SpeedAuditSeventeenTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-17-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    /// Waits for the first frame, then moves every stroke of a record an older build left, as before.
    func testTheWritingMoveWaitsForTheFirstFrameAndKeepsEveryStroke() async throws {
        let previous = Store.n2Backup
        defer { Store.n2Backup = previous }
        Store.n2Backup = true
        let strokes = (0..<3).map { DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, Double($0) * 8, 0.5], [160, Double($0) * 8 + 4, 0.5]]) }
        let section = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .margin, height: 40)
        section.drawing = try PageWritings.encoded(strokes)
        context.insert(section)
        try context.save()
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-speed-17m-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        model.holdLaunch(folder: folder)
        model.moveWritingInBackground()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(model.actions.writingPieces(place: section.uid).isEmpty, "held: nothing read or moved before the first frame")
        model.endLaunchHold()
        var pieces: [WritingPiece] = []
        for _ in 0..<60 {
            pieces = model.actions.writingPieces(place: section.uid)
            if !pieces.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(pieces.flatMap(\.elementList).compactMap { $0.value(DrawingData.Stroke.self) }.map(\.points), strokes.map(\.points), "every stroke, as written")
    }

    func testTheHoldWaitsForItsEndAndThenLetsWorkGo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-speed-17-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        model.holdLaunch(folder: folder)
        XCTAssertTrue(model.launchHeld)
        var ran = false
        let waiting = Task { @MainActor in await self.model.afterLaunchHold(); ran = true }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(ran, "held: the work waits for the first frame")
        model.endLaunchHold()
        await waiting.value
        XCTAssertTrue(ran, "the hold over: it goes")
    }
}
