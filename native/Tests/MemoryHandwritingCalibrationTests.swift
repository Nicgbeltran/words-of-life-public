import PencilKit
import XCTest

final class MemoryHandwritingCalibrationTests: XCTestCase {
    private func snapshot() -> MemoryInkSnapshot {
        let points = [0.0, 0.5].enumerated().map { (index: Int, time: Double) in
            PKStrokePoint(location: CGPoint(x: 30 + index * 40, y: 40), timeOffset: time,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 100)))
        return .init(drawing: PKDrawing(strokes: [stroke]).dataRepresentation(), width: 1000, height: 1600)
    }
    func testTenPromptsHaveExactShownGroundTruthAndEveryNegativeIsDifferent() throws {
        let passages = (0..<4).map { MemoryHandwritingCalibration.Passage(text: "A small lamp will not fade in room \($0).", reference: "Sample \($0)", sourceHash: "hash-\($0)") }
        let prompts = MemoryHandwritingCalibration.prompts(passages)
        XCTAssertEqual(prompts.count, 10)
        XCTAssertEqual(prompts.prefix(4).map(\.shown), passages.map(\.text))
        XCTAssertEqual(Set(prompts.compactMap(\.alteration)), ["omitted", "changed", "negation", "swapped", "extra", "repeated"])
        for prompt in prompts.suffix(6) {
            XCTAssertFalse(MemoryTextComparison.compare(target: prompt.baseline, answer: prompt.shown).clean)
            XCTAssertTrue(MemoryTextComparison.compare(target: prompt.shown, answer: prompt.shown).clean)
        }
        XCTAssertTrue(MemoryHandwritingCalibration.prompts(Array(passages.prefix(3))).isEmpty)
    }
    func testCaptureLoadsOriginalInkTimingSizeSourceAndRemovesReversibly() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-calibration-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let prompt = MemoryHandwritingCalibration.Prompt(id: "test", shown: "A blue lamp", baseline: "A red lamp",
                                                        reference: "Sample 1:1", sourceHash: "private-source-hash", alteration: "changed")
        let ink = snapshot()
        let saved = try MemoryHandwritingCalibration.save(ink, prompt: prompt, to: folder)
        let loaded = try XCTUnwrap(MemoryHandwritingCalibration.load(from: folder).first)
        XCTAssertEqual(loaded.snapshot.drawing, ink.drawing)
        XCTAssertEqual(loaded.page.prompt.shown, "A blue lamp")
        XCTAssertEqual(loaded.page.prompt.baseline, "A red lamp")
        XCTAssertEqual(loaded.page.prompt.sourceHash, prompt.sourceHash)
        XCTAssertEqual(loaded.page.width, 1000); XCTAssertEqual(loaded.page.height, 1600)
        XCTAssertEqual(loaded.page.id, saved.id)
        XCTAssertEqual(loaded.page.timing.first?.created, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(try XCTUnwrap(loaded.page.timing.first?.offsets.last), 0.5, accuracy: 0.0001)
        XCTAssertTrue(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        try MemoryHandwritingCalibration.removePages(in: folder)
        XCTAssertTrue(try MemoryHandwritingCalibration.load(from: folder).isEmpty)
        try MemoryHandwritingCalibration.restorePages(in: folder)
        XCTAssertEqual(try MemoryHandwritingCalibration.load(from: folder).first?.snapshot.drawing, ink.drawing)
        let incomplete = folder.appending(path: ".pending-invalid")
        try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
        XCTAssertEqual(try MemoryHandwritingCalibration.load(from: folder).count, 1)
        XCTAssertThrowsError(try MemoryHandwritingCalibration.save(.init(drawing: ink.drawing, width: .infinity, height: 1000), prompt: prompt, to: folder))
    }
}
