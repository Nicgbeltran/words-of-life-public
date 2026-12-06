import CoreGraphics
import CoreText
import SwiftData
import XCTest

/// Handwriting searched by on-device recognition, with his corrections synced (idea 56).
@MainActor
final class HandwritingSearchTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.handwritingIndex = HandwritingIndex(folder: nil)
        return model
    }

    /// Words written as pen strokes: each letter's outline traced, as a hand would draw it.
    static func written(_ text: String, x: Double, y: Double, size: Double = 64) -> [DrawingData.Stroke] {
        SyntheticHandwriting.written(text, x: x, y: y, size: size)
    }

    func testReadsWhatsWrittenAndWhereOnThePage() throws {
        let page = DrawingData(width: 1000, height: 900, paper: "lined",
                               strokes: Self.written("Held by God", x: 60, y: 80)
                                   + Self.written("Romans eight", x: 60, y: 600)
                                   // A highlighter's wash across the first line isn't read.
                                   + [.init(tool: "marker", color: "gold", size: 30, points: [[40, 120, 0.5], [700, 120, 0.5]])])
        let lines = HandwritingReading.read(page)
        let text = HandwritingReading.text(lines).lowercased()
        XCTAssertTrue(text.contains("held by god"), text)
        XCTAssertTrue(text.contains("romans"), text)
        let held = try XCTUnwrap(HandwritingReading.line(matching: "god", in: lines))
        XCTAssertLessThan(held.y, 300, "the line found is the one at the top of the page")
        XCTAssertGreaterThan(try XCTUnwrap(HandwritingReading.line(matching: "romans", in: lines)).y, 500)
        XCTAssertTrue(HandwritingReading.read(DrawingData(width: 1000, height: 400, paper: "plain", strokes: [])).isEmpty)
    }

    func testATallPageIsReadInOverlappingBands() {
        let page = CGRect(x: 0, y: 0, width: 1000, height: 6000)
        let bands = HandwritingReading.bands(for: CGRect(x: 100, y: 100, width: 800, height: 5000), page: page)
        XCTAssertGreaterThan(bands.count, 4)
        for (a, b) in zip(bands, bands.dropFirst()) { XCTAssertLessThan(b.minY, a.maxY, "bands overlap") }
        XCTAssertEqual(bands.last?.maxY ?? 0, 5120, accuracy: 0.5)
        XCTAssertEqual(HandwritingReading.bands(for: CGRect(x: 100, y: 100, width: 800, height: 300), page: page).count, 1)
    }

    func testCorrectionsAreHisSyncedAndNewestWins() throws {
        let actions = StudyActions(context: container.mainContext, device: "iPad")
        let drawing = try actions.saveDrawing(DrawingData(width: 1000, height: 300, paper: "plain", strokes: Self.written("Held", x: 10, y: 10)))
        XCTAssertNil(try actions.correctHandwriting(drawing.uid, to: "  ", recognized: "Hcld"), "nothing to correct yet")
        let first = try XCTUnwrap(actions.correctHandwriting(drawing.uid, to: "Held by God", recognized: "Hcld by Ged"))
        XCTAssertNil(try actions.correctHandwriting(drawing.uid, to: "Held by God ", recognized: "Hcld by Ged"), "the same words again")
        let second = try XCTUnwrap(actions.correctHandwriting(drawing.uid, to: "Held by God — Romans 8:28", recognized: "Hcld by Ged"))
        XCTAssertGreaterThanOrEqual(second.createdAt, first.createdAt)
        XCTAssertEqual(actions.handwritingCorrections()[drawing.uid]?.text, "Held by God — Romans 8:28")
        XCTAssertEqual(actions.corrections(of: drawing.uid).count, 2, "the earlier one stays as history")
        XCTAssertEqual(actions.fetch(HistoryEvent.self).filter { $0.kind == "handwriting-corrected" }.count, 2)
        XCTAssertThrowsError(try actions.correctHandwriting("no-such-drawing", to: "x", recognized: ""))
    }

    func testAllNotesFindsHandwritingAndShowsWhere() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 800, paper: "lined", strokes: Self.written("Held", x: 10, y: 10)))
        let written = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 2, end: 2), body: DrawingFormat.reference(drawing.uid))
        _ = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 4, end: 4), body: "Typed words only")
        model.changed()
        // The drawing's link in the note's text ("![Handwritten note](drawing:…)") isn't words he
        // wrote: searching it found every note with a drawing (2026-10-06).
        for words in ["handwritten", "note", "drawing", String(drawing.uid.prefix(8))] {
            model.filter.query = words
            XCTAssertEqual(model.allNotes().count, 0, words)
        }
        model.filter.query = "held by"
        XCTAssertEqual(model.allNotes().count, 0, "not read yet")
        // As this device's reading finds it (the lines put in as HandwritingIndex.catchUp would).
        let index = try XCTUnwrap(model.handwritingIndex)
        XCTAssertEqual(index.waiting(model), [drawing.uid])
        index.store(drawing.uid, [.init(text: "Sermon notes", x: 20, y: 20, width: 400, height: 50),
                                  .init(text: "Held by God", x: 20, y: 400, width: 380, height: 60)])
        XCTAssertEqual(index.waiting(model), [])
        XCTAssertEqual(model.allNotes().map(\.uid), [written.uid])
        let match = try XCTUnwrap(model.handwritingMatch(in: written, query: "held by"))
        XCTAssertEqual(match.line?.y, 400, "the part of the page holding the words")
        XCTAssertEqual(match.text, "Held by God")
        XCTAssertFalse(match.corrected)
        // His correction is searched instead, and named as his.
        try model.actions.correctHandwriting(drawing.uid, to: "Sermon notes\nHeld by God, Romans 8:28", recognized: "Sermon notes\nHeld by God")
        model.changed()
        model.filter.query = "8:28 held"
        XCTAssertEqual(model.allNotes().map(\.uid), [written.uid])
        XCTAssertEqual(model.handwritingMatch(in: written, query: "8:28 held")?.corrected, true)
        // Back to the recognized words.
        try model.actions.correctHandwriting(drawing.uid, to: "", recognized: "")
        model.changed()
        XCTAssertEqual(model.allNotes().count, 0)
    }

    /// A passage typed in the search means the Bible's verses (AGENTS.md): a note on a
    /// commentary's page with the same book, chapter and verse isn't on it, unless its words name it.
    func testAPassageSearchMeansTheBible() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let verse = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 2, end: 2), body: "On the verse")
        var page = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        page.resource = "commentary:mhc"
        _ = try model.actions.newNote(page, body: "On a commentary's page")
        let naming = try model.actions.newNote(page, body: "See Example 1:2.")
        let mark = try model.actions.highlight(StudyActions.anchor(in: chapter, start: 2, end: 2), color: "gold")
        _ = try model.actions.highlight(page, color: "gold")
        model.changed()
        model.filter.query = "Example 1:2"
        XCTAssertEqual(Set(model.allNotes().map(\.uid)), [verse.uid, naming.uid])
        model.filter.view = "Highlights"
        XCTAssertEqual(model.allHighlights().map(\.uid), [mark.uid])
    }

    func testClaudeGivesHandwritingItsWords() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let first = try model.actions.saveDrawing(DrawingData(width: 1000, height: 300, paper: "plain", strokes: Self.written("One", x: 10, y: 10)))
        let second = try model.actions.saveDrawing(DrawingData(width: 1000, height: 300, paper: "plain", strokes: Self.written("Two", x: 10, y: 10)))
        let note = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1),
                                             body: DrawingFormat.reference(first.uid) + "\n\n" + DrawingFormat.reference(second.uid))
        model.handwritingIndex?.store(second.uid, [.init(text: "Twe", x: 0, y: 0, width: 10, height: 10)])
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "h", "model": "claude-opus-5-5", "request": "fix my handwriting's words", "ops": ops], name: "h", model: model)
        }
        let did = run([["op": "correctHandwriting", "note": note.uid, "drawing": 2, "text": "Two"]])
        XCTAssertTrue(did.problems.isEmpty, "\(did.problems)")
        XCTAssertEqual(did.outcomes.first?.made["drawing"], second.uid)
        let kept = try XCTUnwrap(model.actions.handwritingCorrections()[second.uid])
        XCTAssertEqual([kept.text, kept.recognized], ["Two", "Twe"])
        XCTAssertEqual(run([["op": "correctHandwriting", "note": note.uid, "drawing": 2, "text": "Two"]]).outcomes.map(\.status), ["skip"])
        // No drawing number: the first; a drawing the note hasn't, or no words given, is refused.
        XCTAssertEqual(run([["op": "correctHandwriting", "note": note.uid, "text": "One"]]).outcomes.first?.made["drawing"], first.uid)
        XCTAssertFalse(run([["op": "correctHandwriting", "note": note.uid, "drawing": 3, "text": "x"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "correctHandwriting", "note": note.uid]]).problems.isEmpty)
    }

    func testTheReadingIsKeptBesideTheStore() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-hand-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let index = HandwritingIndex(folder: folder)
        index.store("d1", [.init(text: "Held by God", x: 1, y: 2, width: 3, height: 4)])
        try await index.worker.saveLegacy("d1", entry: .init(version: HandwritingReading.version, lines: index.lines("d1") ?? []))
        let saved = try await PieceHandwritingStore(folder: folder).legacy()
        XCTAssertEqual(saved["d1"]?.lines.first?.text, "Held by God")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "Handwriting/pieces.sqlite3").path))
    }
}
