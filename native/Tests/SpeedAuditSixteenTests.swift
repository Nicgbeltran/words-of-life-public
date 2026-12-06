import SwiftData
import XCTest

/// Lane speed-audit-16 (2026-11-08): what a launch's first seconds no longer hold the main thread for.
@MainActor final class SpeedAuditSixteenTests: XCTestCase {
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
                         defaults: UserDefaults(suiteName: "wol-speed-16-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func saved(_ drawing: DrawingData) throws -> String {
        let row = try actions.saveDrawing(drawing)
        return row.uid
    }

    /// The text boxes read alone are the ones the whole page gives, and a page of ink alone gives none.
    func testDrawingTextsAreTheWholePagesTexts() throws {
        var withWords = DrawingData(height: 300, paper: "plain", strokes: [DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[1, 1, 0.5], [2, 2, 0.5]])])
        let box = try XCTUnwrap(try? JSONDecoder().decode(DrawingData.Text.self, from: Data(#"{"text":"Romans 8:1","x":10,"y":10,"width":200,"size":40,"color":"ink"}"#.utf8)))
        withWords.texts = [box]
        let uid = try saved(withWords)
        let read = try XCTUnwrap(actions.drawingTexts(uid))
        XCTAssertEqual(read, try XCTUnwrap(actions.drawing(uid)).texts, "the page's own text boxes")
        XCTAssertEqual(read.map(\.text), ["Romans 8:1"])
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[1, 1, 0.5], [2, 2, 0.5]])
        XCTAssertEqual(actions.drawingTexts(try saved(DrawingData(height: 300, paper: "plain", strokes: [stroke]))), [], "ink and no boxes: none")
        XCTAssertNil(actions.drawingTexts("no-such-drawing"), "not here yet")
    }

    /// The daily copy is read in pieces and still written whole.
    func testTheDailyCopyIsStillWritten() async throws {
        _ = try actions.newNote(try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2), body: "A note for the copy")
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-speed-16-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paced = ReaderWork.count(of: "snapshotPaced")
        await try XCTUnwrap(Backups.scheduleIfDue(context, folder: folder)).value
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(files.count, 1)
        let data = try Data(contentsOf: folder.appending(path: files[0]))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("A note for the copy"))
        XCTAssertEqual(ReaderWork.count(of: "snapshotPaced"), paced + 1, "read in pieces")
    }
}
