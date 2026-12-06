import CoreGraphics
import SwiftData
import XCTest
#if canImport(PencilKit)
import PencilKit
#endif

final class MarkReadingTests: XCTestCase {
    func stroke(_ points: [[Double]], tool: String = "pen") -> DrawingData.Stroke {
        .init(tool: tool, color: "ink", size: 1, points: points)
    }
    func testPrayerAndActionKeepTheVisiblePartOfAConnectedStroke() {
        let connected = stroke([[0, 100, 0.5], [1000, 100, 0.5]])
        let data = DrawingData(width: 1000, height: 400, paper: "lined", strokes: [connected, stroke([[80, 100, 0.5]], tool: "marker")])
        for purpose in [QuestionPurpose.prayer, .action] {
            let mark = QuestionMark(rect: CGRect(x: 80, y: 80, width: 200, height: 40), purpose: purpose,
                                    outline: [80, 80, 280, 80, 280, 120, 80, 120])
            XCTAssertTrue(Questions.handwriting(data.strokes, in: mark, page: CGSize(width: 1000, height: 400)).strokes.isEmpty,
                          "the old 60% sampled-point rule drops the whole connected stroke")
            let selected = MarkReading.region(data, mark: mark)
            XCTAssertEqual(selected.strokes.count, 1)
            XCTAssertTrue(selected.strokes[0].points.allSatisfy { $0[0] >= 80 && $0[0] <= 280 })
            XCTAssertFalse(MarkReading.bands(selected).isEmpty)
        }
    }
    func testTinyInkScalesUpAndImagesStayBounded() throws {
        let tiny = CGRect(x: 0, y: 0, width: 90, height: 28)
        let size = try XCTUnwrap(MarkReading.imageSize(tiny))
        XCTAssertGreaterThan(size.scale, 3)
        let data = DrawingData(width: 1000, height: 400, paper: "grid", strokes: [stroke([[20, 20, 0.5], [50, 22, 0.5]])])
        let image = try XCTUnwrap(MarkReading.render(data, band: tiny))
        XCTAssertEqual(image.width, size.width)
        for band in [CGRect(x: 0, y: 0, width: 6000, height: 6000), CGRect(x: 0, y: 0, width: 6000, height: 10)] {
            let bounded = try XCTUnwrap(MarkReading.imageSize(band))
            XCTAssertLessThanOrEqual(max(bounded.width, bounded.height), 2200)
            XCTAssertLessThanOrEqual(bounded.width * bounded.height, 3_004_400)
        }
        XCTAssertNil(MarkReading.imageSize(CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 20)))
    }
    func testRenderingExcludesHighlighterAndTypedWords() throws {
        let empty = DrawingData(width: 300, height: 100, paper: "lined", strokes: [])
        var marker = empty
        marker.strokes = [stroke([[20, 20, 0.5], [250, 20, 0.5]], tool: "marker")]
        marker.texts = [.init(x: 20, y: 40, width: 200, size: 20, color: "ink", text: "Synthetic printed text")]
        let band = CGRect(x: 0, y: 0, width: 300, height: 100)
        let a = try XCTUnwrap(MarkReading.render(empty, band: band)?.dataProvider?.data) as Data
        let b = try XCTUnwrap(MarkReading.render(marker, band: band)?.dataProvider?.data) as Data
        XCTAssertEqual(a, b)
    }
    func testCandidatesAreConservativeAndRowsReadLeftToRight() {
        let choices: [MarkReading.Candidate] = [.init(text: "Study covenent", confidence: 0.65), .init(text: "Study covenant", confidence: 0.68)]
        XCTAssertEqual(MarkReading.choose(choices, vocabulary: ["Study", "covenant"])?.text, "Study covenant")
        let invented = choices + [.init(text: "Study covenant tomorrow", confidence: 1)]
        XCTAssertEqual(MarkReading.choose(invented, vocabulary: ["covenant", "tomorrow"])?.text, "Study covenant")
        let rows = MarkReading.rows([
            .init(box: CGRect(x: 80, y: 20, width: 60, height: 20), candidates: [.init(text: "morning", confidence: 0.9)]),
            .init(box: CGRect(x: 10, y: 20, width: 60, height: 20), candidates: [.init(text: "Each", confidence: 0.9)]),
            .init(box: CGRect(x: 10, y: 70, width: 100, height: 20), candidates: [.init(text: "read", confidence: 0.9)])])
        XCTAssertEqual(rows.map { $0.candidates[0].text }, ["Each morning", "read"])
    }
    func testCleanupGuardRailsAndUnavailableFallback() {
        let reading = MarkReading.Result(raw: "Study covenent", text: "Study covenent")
        XCTAssertEqual(MarkReading.cleaned(reading, proposal: nil, evidence: [], vocabulary: ["covenant"]), reading)
        XCTAssertEqual(MarkReading.cleaned(reading, proposal: "Study covenant", evidence: [], vocabulary: ["covenant"]).suggestion, "Study covenant")
        let clean = MarkReading.Result(raw: "Study covenant", text: "Study covenant")
        XCTAssertEqual(MarkReading.cleaned(clean, proposal: "Study covenant", evidence: [], vocabulary: ["covenant"]), clean)
        for proposal in ["Study covenant tomorrow", "Study", "Tomorrow study covenant", "Study salvation", "Study covenant!"] {
            XCTAssertNil(MarkReading.guarded(proposal, raw: reading.text, evidence: [], vocabulary: ["covenant", "salvation", "tomorrow"]))
        }
        XCTAssertNil(MarkReading.guarded("We can pray", raw: "We cannot pray", evidence: ["We can pray"], vocabulary: []))
        XCTAssertNil(MarkReading.guarded("Read Romans 9", raw: "Read Romans 8", evidence: ["Read Romans 9"], vocabulary: []))
        XCTAssertNil(MarkReading.guarded("live", raw: "love", evidence: ["live"], vocabulary: ["love"]))
        XCTAssertNil(MarkReading.guarded("Read eachday", raw: "Read each day", evidence: [], vocabulary: []))
        XCTAssertNil(MarkReading.guarded("Read each day", raw: "Read eachday", evidence: [], vocabulary: ["each", "day"]), "segmentation requires a person’s correction")
        XCTAssertNil(MarkReading.guarded("Read eachday!", raw: "Read each day", evidence: [], vocabulary: []))
    }
    func testAllConfigurationsAndAlternativesAreMeasured() {
        let ink = DrawingData(width: 1000, height: 400, paper: "plain", strokes: [stroke([[10, 10, 0.5], [100, 30, 0.5]])])
        var calls: [MarkReading.Configuration] = []
        let evaluated = MarkReading.evaluate(ink, vocabulary: ["covenant"]) { _, band, config, _ in
            calls.append(config)
            let text = config == .uncorrected ? "Study covenent" : "Study covenant"
            return [.init(box: band, candidates: [.init(text: text, confidence: 0.8)])]
        }
        XCTAssertEqual(calls, MarkReading.Configuration.allCases)
        XCTAssertEqual(evaluated.result.raw, "Study covenent")
        XCTAssertEqual(evaluated.result.text, "Study covenant")
        XCTAssertTrue(evaluated.passes.allSatisfy { $0.milliseconds >= 0 })
    }
    func testOversizedAndUnreadableInkNeverProducesAPartialLabel() {
        var many: [DrawingData.Stroke] = []
        for row in 0..<17 {
            let y = Double(row) * 40 + 10
            many.append(stroke([[10, y, 0.5], [60, y + 1, 0.5]]))
        }
        let data = DrawingData(width: 1000, height: 1000, paper: "plain", strokes: many)
        var called = false
        let evaluated = MarkReading.evaluate(data, vocabulary: []) { _, _, _, _ in called = true; return [] }
        XCTAssertFalse(called)
        XCTAssertTrue(evaluated.result.text.isEmpty)
        let unreadable = MarkReading.evaluate(DrawingData(width: 1000, height: 1000, paper: "plain", strokes: [many[0]]), vocabulary: []) { _, _, _, _ in [] }
        XCTAssertTrue(unreadable.result.text.isEmpty)
    }
    #if canImport(PencilKit)
    func testErasedPencilKitInkDoesNotReachTheRenderer() throws {
        let original = DrawingData(width: 1000, height: 400, paper: "plain", strokes: [stroke([[20, 50, 0.5], [240, 50, 0.5]])])
        var pk = try XCTUnwrap(PencilConversion.pencilKit(original, width: 1000).strokes.first)
        let mask = InkMask(rect: CGRect(x: 20, y: 40, width: 60, height: 20))
        pk.mask = mask
        let visible = PencilConversion.strokes(PKDrawing(strokes: [pk]), width: 1000, height: 400)
        XCTAssertFalse(visible.isEmpty)
        XCTAssertTrue(visible.flatMap(\.points).allSatisfy { $0[0] <= 81 })
    }
    #endif
}

@MainActor
final class MarkLabelTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }
    func flag() -> QuestionFlag {
        let flag = QuestionFlag(purpose: .prayer); flag.drawingUID = "synthetic-drawing"
        container.mainContext.insert(flag)
        return flag
    }
    func testOriginAndReadAgainProtectEvenAnEmptyUserCorrection() throws {
        let f = flag(), result = MarkReading.Result(raw: "Covenent", text: "Covenant", suggestion: "covenant")
        XCTAssertTrue(try actions.recordReading(result, for: f.uid))
        XCTAssertEqual(f.labelOrigin, "recognized")
        let first = f.labelRevision
        XCTAssertTrue(try actions.recordReading(.init(raw: "Read", text: "Read"), for: f.uid, lease: .init(f)))
        XCTAssertNotEqual(f.labelRevision, first)
        try actions.label(f, "")
        XCTAssertEqual(f.labelOrigin, "user")
        XCTAssertFalse(try actions.recordReading(result, for: f.uid))
        XCTAssertEqual(f.label, "")
        let legacy = flag(); legacy.label = "Older words"
        XCTAssertFalse(try actions.recordReading(result, for: legacy.uid))
    }
    func testStaleResultsLoseToCorrectionsRemovalAndDrawingChanges() throws {
        let result = MarkReading.Result(raw: "Read", text: "Read")
        let f = flag(), lease = MarkLabel.Lease(f)
        try actions.label(f, "My words")
        XCTAssertFalse(try actions.recordReading(result, for: f.uid, lease: lease))
        let moved = flag(), movedLease = MarkLabel.Lease(moved)
        moved.drawingUID = "new-drawing"
        XCTAssertFalse(try actions.recordReading(result, for: moved.uid, lease: movedLease))
        let removed = flag(), removedLease = MarkLabel.Lease(removed)
        removed.removedAt = .now
        XCTAssertFalse(try actions.recordReading(result, for: removed.uid, lease: removedLease))
        XCTAssertFalse(try actions.recordReading(.init(raw: "", text: ""), for: moved.uid))
    }
    func testLateMachineFieldsCannotClearAnExplicitSyncedCorrection() throws {
        let f = flag()
        try actions.label(f, "My correction")
        let revision = f.wordRevision
        // Simulate a late machine reading merged from a device that did not see the correction.
        f.label = "Late reading"; f.labelOrigin = "recognized"; f.labelRevision = "late-reading"
        XCTAssertEqual(MarkLabel.mark(f).label, "My correction")
        XCTAssertEqual(f.wordOrigin, "user"); XCTAssertEqual(f.wordRevision, revision)
        XCTAssertFalse(try actions.recordReading(.init(raw: "Other read", text: "Other read"), for: f.uid))
        try actions.label(f, "")
        f.label = "Another late read"; f.labelOrigin = "recognized"
        XCTAssertEqual(f.wordLabel, "")
        XCTAssertEqual(f.wordOrigin, "user")
    }
    func testInvalidReadingDoesNotPartlyMutateTheFlag() throws {
        let f = flag()
        XCTAssertThrowsError(try actions.recordReading(.init(raw: String(repeating: "x", count: Questions.labelLimit + 1), text: "Short"), for: f.uid))
        XCTAssertEqual(f.label, ""); XCTAssertEqual(f.labelOrigin, "")
    }
    func testProvenanceSurvivesArchiveRecoveryAndTransforms() throws {
        let f = flag()
        XCTAssertTrue(try actions.recordReading(.init(raw: "Covenent", text: "Covenant", suggestion: "covenant"), for: f.uid))
        let mark = MarkLabel.mark(f)
        let restored = try JSONDecoder().decode(QuestionMark.self, from: JSONEncoder().encode(mark))
        XCTAssertEqual(restored, mark)
        XCTAssertEqual(mark.applying(.init(translationX: 10, y: 20), page: CGSize(width: 1000, height: 1000)).labelOrigin, "recognized")
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try Questions.importRows(Questions.exportRows([f]), context: other.mainContext), 1)
        let imported = try XCTUnwrap(other.mainContext.fetch(FetchDescriptor<QuestionFlag>()).first)
        XCTAssertEqual(imported.rawLabel, f.rawLabel); XCTAssertEqual(imported.labelOrigin, f.labelOrigin)
        XCTAssertEqual(imported.labelSuggestion, f.labelSuggestion); XCTAssertEqual(imported.labelRevision, f.labelRevision)
    }
    func testControllerDropsAReadAfterInkChanges() async throws {
        let controller = DrawingController(), mark = QuestionMark(rect: CGRect(x: 10, y: 10, width: 100, height: 80))
        controller.addQuestion(mark)
        controller.markRecognizer = { _ in Thread.sleep(forTimeInterval: 0.05); return .init(raw: "Read", text: "Read") }
        var told = false
        controller.readingRead = { _, _, _, _, _ in
            told = true
            return .init(accepted: false, mark: nil, lease: nil)
        }
        controller.readWords(for: mark.id) { DrawingData(width: 1000, height: 400, paper: "plain", strokes: []) }
        controller.changes += 1
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(controller.questions[0].label, "")
        XCTAssertFalse(told)
    }
    func testRepeatedCanvasReadsKeepTheSavedRevisionInStep() async throws {
        let f = flag(), controller = DrawingController(), original = MarkLabel.mark(f)
        controller.questions = [original]; controller.questionsBaseline = [original]
        controller.savedDrawingUID = f.drawingUID
        controller.savedMarkLeases = [f.uid: .init(f)]
        controller.markRecognizer = { _ in .init(raw: "Synthetic read", text: "Synthetic read") }
        controller.readingRead = { (id: String, result: MarkReading.Result, expected: QuestionMark, source: MarkLabel.Lease?, _: Bool) -> MarkLabel.Delivery in
            XCTAssertTrue((try? self.actions.recordReading(result, for: id, lease: source, expected: expected)) ?? false)
            return .init(accepted: true, mark: MarkLabel.mark(f), lease: .init(f))
        }
        for _ in 0..<2 {
            let previous = f.labelRevision
            controller.readWords(for: f.uid) { DrawingData(width: 1000, height: 300, paper: "plain", strokes: []) }
            for _ in 0..<80 where f.labelRevision == previous { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertNotEqual(f.labelRevision, previous)
            XCTAssertEqual(controller.questions[0].labelRevision, f.labelRevision)
            XCTAssertEqual(controller.questionsBaseline[0].labelRevision, f.labelRevision)
        }
    }
}
