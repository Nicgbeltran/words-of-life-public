import XCTest

/// Opt-in ONLY. No store access, uploads, bundled private ink, or transcript in test output.
/// Supply an explicit folder of saved DrawingData snapshots and a manifest; truth may be added later.
final class MarkReadingEvaluationTests: XCTestCase {
    struct Sample: Decodable {
        var id: String
        var drawing: String
        var mark: QuestionMark
        var truth: String?
        var confirmed: Bool?
        var vocabulary: [String]?
    }
    struct Manifest: Decodable { var samples: [Sample] }

    static func errors(_ text: String, truth: String) -> Int {
        let a = MarkReading.tokens(text), b = MarkReading.tokens(truth)
        var previous = Array(0...b.count)
        for (i, word) in a.enumerated() {
            var row = [i + 1]
            for (j, wanted) in b.enumerated() { row.append(min(row[j] + 1, previous[j + 1] + 1, previous[j] + (word == wanted ? 0 : 1))) }
            previous = row
        }
        return previous.last ?? 0
    }
    func testSavedMarksPrivately() async throws {
        guard let path = ProcessInfo.processInfo.environment["WOL_MARK_EVAL_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_WOL_MARK_EVAL_DIR to an explicit private evaluation folder")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        // This is an evaluation corpus, never the live store or its export directory.
        XCTAssertFalse(folder.path.contains("Library/Application Support/Words of Life"))
        guard !folder.path.contains("Library/Application Support/Words of Life") else { return }
        let manifestBytes = try Data(contentsOf: folder.appending(path: "marks.json"))
        guard manifestBytes.count < 2_000_000 else { throw NSError(domain: "MarkEvaluation", code: 1) }
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestBytes)
        guard manifest.samples.count <= 100 else { throw NSError(domain: "MarkEvaluation", code: 2) }
        var rows: [[String: Any]] = []
        for sample in manifest.samples {
            let file = folder.appending(path: sample.drawing).resolvingSymlinksInPath()
            guard file.path.hasPrefix(folder.path + "/") else { throw NSError(domain: "MarkEvaluation", code: 3) }
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 16_000_000 else { throw NSError(domain: "MarkEvaluation", code: 4) }
            let data = try DrawingFormat.decode(Data(contentsOf: file))
            let page = CGSize(width: data.width, height: data.height)
            let baselineStart = Date()
            let baseline = await Task.detached {
                Questions.words(in: Questions.handwriting(data.strokes, in: sample.mark, page: page))
            }.value
            let baselineTime = Date().timeIntervalSince(baselineStart) * 1000
            let start = Date()
            let vocabulary = MarkReading.vocabulary(sample.vocabulary ?? [])
            let evaluation = await MarkReadingWorker.shared.evaluate({ MarkReading.region(data, mark: sample.mark) }, vocabulary: vocabulary)
            var row: [String: Any] = ["id": sample.id, "version": MarkReading.version, "baseline": baseline,
                "raw": evaluation.result.raw, "reading": evaluation.result.text, "suggestion": evaluation.result.suggestion,
                "visible_strokes": evaluation.strokeCount, "baseline_ms": baselineTime,
                "total_ms": Date().timeIntervalSince(start) * 1000,
                "configurations": evaluation.passes.map { pass -> [String: Any] in
                    let text = pass.lines.compactMap { $0.candidates.first?.text }.joined(separator: " ")
                    var detail: [String: Any] = ["configuration": pass.configuration.rawValue, "reading": text,
                        "milliseconds": pass.milliseconds, "candidates": pass.lines.map { $0.candidates.map(\.text) }]
                    if sample.confirmed == true, let truth = sample.truth { detail["word_errors"] = Self.errors(text, truth: truth) }
                    return detail
                }]
            if sample.confirmed == true, let truth = sample.truth, !MarkReading.tokens(truth).isEmpty {
                let words = MarkReading.tokens(truth).count
                row["truth_words"] = words
                row["baseline_word_errors"] = Self.errors(baseline, truth: truth)
                row["reading_word_errors"] = Self.errors(evaluation.result.text, truth: truth)
                row["reading_wer"] = Double(Self.errors(evaluation.result.text, truth: truth)) / Double(words)
                if !evaluation.result.suggestion.isEmpty { row["suggestion_word_errors"] = Self.errors(evaluation.result.suggestion, truth: truth) }
            } else { row["unscored"] = true }
            rows.append(row)
        }
        let output = try JSONSerialization.data(withJSONObject: ["version": MarkReading.version, "samples": rows], options: [.prettyPrinted, .sortedKeys])
        try output.write(to: folder.appending(path: "results.json"), options: .atomic)
        // No private readings printed. Integrator inspects this local file, not XCTest attachments.
        XCTAssertEqual(rows.count, manifest.samples.count)
    }
    func testWordErrorScoringKeepsRepeatedWordsAndOmissions() {
        XCTAssertEqual(Self.errors("read each each day", truth: "read each day"), 1)
        XCTAssertEqual(Self.errors("read day", truth: "read each day"), 1)
        XCTAssertEqual(Self.errors("Read each day!", truth: "read each day"), 0)
    }
}
