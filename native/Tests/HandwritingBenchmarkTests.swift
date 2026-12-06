import XCTest

/// Evaluation uses ordinary unit-cost word edits, independently of practice's
/// prefix/anchor/spacing policy. Otherwise an ambiguous split could score 100% accuracy.
struct MemoryBenchmarkMetrics {
    struct Alignment {
        let inputs: [Int?]
        let mistakes: [Int]
        let extras: [Int]
        var errors: Int { mistakes.count + extras.count }
    }
    static func align(_ target: [MemoryTextComparison.Word], _ reading: [MemoryTextComparison.Word]) -> Alignment {
        let a = target.map(\.boundaryForm), b = reading.map(\.boundaryForm)
        let n = a.count, m = b.count, columns = m + 1
        var costs = Array(repeating: 0, count: (n + 1) * columns)
        var steps = Array(repeating: UInt8(0), count: costs.count)
        for i in 0...n { costs[i * columns] = i; steps[i * columns] = 1 }
        for j in 0...m { costs[j] = j; steps[j] = 2 }
        if n > 0 && m > 0 {
            for i in 1...n {
                for j in 1...m {
                    let at = i * columns + j
                    let diagonal = costs[at - columns - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                    let missing = costs[at - columns] + 1, extra = costs[at - 1] + 1
                    costs[at] = min(diagonal, missing, extra)
                    steps[at] = costs[at] == diagonal ? 0 : costs[at] == missing ? 1 : 2
                }
            }
        }
        var i = n, j = m, inputs = Array<Int?>(repeating: nil, count: n)
        var mistakes: [Int] = [], extras: [Int] = []
        while i > 0 || j > 0 {
            switch steps[i * columns + j] {
            case 0:
                inputs[i - 1] = j - 1
                if a[i - 1] != b[j - 1] { mistakes.append(i - 1) }
                i -= 1; j -= 1
            case 1: mistakes.append(i - 1); i -= 1
            default: extras.append(j - 1); j -= 1
            }
        }
        return Alignment(inputs: inputs, mistakes: mistakes.sorted(), extras: extras.sorted())
    }
    static func latencySummary(_ samples: [Double]) -> (median: Double, p95: Double)? {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        return (median, sorted[max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1)])
    }
    struct Decisions { let expected: Int; let caught: Int; let falseCorrect: Int; let unresolved: Int }
    static func decisions(baseline: String, shown: String, reading: [MemoryTextComparison.Word],
                          practice: MemoryTextComparison.Result) -> Decisions {
        let written = MemoryTextComparison.words(shown)
        let expected = align(MemoryTextComparison.words(baseline), written)
        let transcript = align(written, reading)
        var caught = 0, falseCorrect = 0
        for at in expected.mistakes where practice.target.indices.contains(at) {
            switch practice.target[at].status {
            case .wrong, .missing: caught += 1
            case .matched: falseCorrect += 1
            case .unclear: break
            }
        }
        for writtenIndex in expected.extras {
            // Follow this actual extra through transcript alignment. Merely finding
            // some other extra on the page cannot earn mistake-detection credit.
            if let inputIndex = transcript.inputs[writtenIndex] {
                if let extra = practice.extras.first(where: { $0.index == inputIndex }) {
                    if !extra.requiresConfirmation { caught += 1 }
                } else {
                    let paired = practice.target.filter { $0.inputIndices.contains(inputIndex) }
                    if paired.contains(where: { $0.status == .wrong }) { caught += 1 }
                    else if !paired.isEmpty && paired.allSatisfy({ $0.status == .matched }) { falseCorrect += 1 }
                }
            } else if practice.unclear == 0 { falseCorrect += 1 }
        }
        return Decisions(expected: expected.errors, caught: caught, falseCorrect: falseCorrect,
                         unresolved: expected.errors - caught - falseCorrect)
    }
}

/// Opt-in, private data only. TEST_RUNNER_WOL_CALIBRATION_DIR for xcodebuild, plain WOL_ for xctest.
final class HandwritingBenchmarkTests: XCTestCase {
    private struct Score: Codable {
        let page: String
        let reference: String
        let sourceHash: String
        let shown: String
        let baseline: String
        let configuration: String
        let alteration: String?
        let run: Int
        let words: Int
        let wordAccuracy: Double
        let wordErrors: Int
        let wordErrorRate: Double
        let engineConfiguration: VisionMemoryHandwritingEngine.Configuration
        let expectedMistakes: Int
        let expectedPositions: [Int]
        let expectedExtras: [String]
        let caughtMistakes: Int
        let unresolvedMistakes: Int
        let falseCorrect: Bool
        let falseCorrectMistakes: Int
        let unclear: Int
        let unclearRate: Double
        let practiceWords: Int
        let seconds: Double
        let lines: [MemoryRecognition.Line]
        let verificationLines: [MemoryRecognition.Line]
        let comparison: MemoryTextComparison.Result
    }
    private struct Report: Codable {
        let format: Int
        let captured: Date
        let operatingSystem: String
        let runsPerConfiguration: Int
        let pages: Int
        let scores: [Score]
    }
    func testWordErrorMetricCountsBoundariesAndUnboundedInsertions() {
        func errors(_ target: String, _ answer: String) -> Int {
            MemoryBenchmarkMetrics.align(MemoryTextComparison.words(target), MemoryTextComparison.words(answer)).errors
        }
        XCTAssertEqual(errors("sunlight", "sun light"), 2)
        XCTAssertEqual(errors("nowhere", "now—here"), 1)
        XCTAssertEqual(errors("red", "red blue green yellow"), 3)
        XCTAssertEqual(errors("red lamp", "red lamp"), 0)
    }
    func testMistakeMetricFollowsTheActualExtraInsteadOfCreditingAnUnrelatedOne() {
        let baseline = "red lamp", shown = "odd red lamp"
        for (answer, caught, falseCorrect) in [("red lamp other", 0, 1), ("odd red lamp", 1, 0), ("red lamp", 0, 1)] {
            let reading = MemoryTextComparison.words(answer)
            let practice = MemoryTextComparison.compare(target: baseline, reading: reading)
            let decisions = MemoryBenchmarkMetrics.decisions(baseline: baseline, shown: shown, reading: reading, practice: practice)
            XCTAssertEqual(decisions.expected, 1)
            XCTAssertEqual(decisions.caught, caught, answer)
            XCTAssertEqual(decisions.falseCorrect, falseCorrect, answer)
        }
        let doubtful: [MemoryTextComparison.Word] = [.init(original: "odd", doubtful: true, presenceDoubtful: true,
            alternatives: [.init(offset: 0, originals: ["odd"], replacement: [])])] + MemoryTextComparison.words(baseline)
        let decisions = MemoryBenchmarkMetrics.decisions(baseline: baseline, shown: shown, reading: doubtful,
                                                         practice: MemoryTextComparison.compare(target: baseline, reading: doubtful))
        XCTAssertEqual(decisions.caught, 0)
        XCTAssertEqual(decisions.falseCorrect, 0)
        XCTAssertEqual(decisions.unresolved, 1)
    }
    func testLatencySummaryUsesMedianAndNearestRankP95() throws {
        XCTAssertNil(MemoryBenchmarkMetrics.latencySummary([]))
        let even = try XCTUnwrap(MemoryBenchmarkMetrics.latencySummary([3, 1]))
        XCTAssertEqual(even.median, 2)
        XCTAssertEqual(even.p95, 3)
        let many = try XCTUnwrap(MemoryBenchmarkMetrics.latencySummary((1...20).map(Double.init)))
        XCTAssertEqual(many.median, 10.5)
        XCTAssertEqual(many.p95, 19)
    }
    func testSavedCalibrationAcrossVisionConfigurations() async throws {
        guard let path = ProcessInfo.processInfo.environment["WOL_CALIBRATION_DIR"], !path.isEmpty else {
            throw XCTSkip("Set WOL_CALIBRATION_DIR to the private HandwritingCalibration folder")
        }
        let source = URL(fileURLWithPath: path, isDirectory: true)
        let output = ProcessInfo.processInfo.environment["WOL_CALIBRATION_REPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? source.appending(path: "Reports", directoryHint: .isDirectory)
        let captures = try MemoryHandwritingCalibration.load(from: source)
        XCTAssertFalse(captures.isEmpty, "No complete calibration pages")
        guard !captures.isEmpty else { return }
        let scores = try await Task.detached(priority: .userInitiated) { () throws -> [Score] in
            var scores: [Score] = []
            for capture in captures {
                let prompt = capture.page.prompt
                let configs = VisionMemoryHandwritingEngine.Configuration.benchmark(words: MemoryTextComparison.words(prompt.baseline).map(\.original))
                for config in configs {
                    for run in 0..<3 {
                        let start = ContinuousClock.now
                        let reading = try VisionMemoryHandwritingEngine(configuration: config).recognize(capture.snapshot)
                        let practice = MemoryTextComparison.compare(target: prompt.baseline, reading: reading.words)
                        let elapsed = start.duration(to: .now)
                        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                        let shown = MemoryTextComparison.words(prompt.shown)
                        let truth = MemoryBenchmarkMetrics.align(shown, reading.words)
                        let expected = MemoryBenchmarkMetrics.align(MemoryTextComparison.words(prompt.baseline), shown)
                        let decisions = MemoryBenchmarkMetrics.decisions(baseline: prompt.baseline, shown: prompt.shown,
                                                                         reading: reading.words, practice: practice)
                        let rate = Double(truth.errors) / Double(max(1, shown.count))
                        scores.append(Score(page: capture.page.id, reference: prompt.reference, sourceHash: prompt.sourceHash,
                                            shown: prompt.shown, baseline: prompt.baseline, configuration: config.name,
                                            alteration: prompt.alteration, run: run, words: shown.count,
                                            wordAccuracy: max(0, 1 - rate), wordErrors: truth.errors, wordErrorRate: rate,
                                            engineConfiguration: config,
                                            expectedMistakes: decisions.expected, expectedPositions: expected.mistakes,
                                            expectedExtras: expected.extras.map { shown[$0].original }, caughtMistakes: decisions.caught,
                                            unresolvedMistakes: decisions.unresolved,
                                            falseCorrect: decisions.expected > 0 && practice.clean,
                                            falseCorrectMistakes: decisions.falseCorrect, unclear: practice.unclear,
                                            unclearRate: Double(practice.unclear) / Double(max(1, practice.target.count + practice.extras.count)),
                                            practiceWords: practice.target.count + practice.extras.count,
                                            seconds: seconds, lines: reading.lines, verificationLines: reading.verificationLines, comparison: practice))
                    }
                }
            }
            return scores
        }.value
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var excluded = output; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let report = Report(format: 2, captured: .now, operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                            runsPerConfiguration: 3, pages: captures.count, scores: scores)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: output.appending(path: "handwriting-benchmark.json"), options: .atomic)
        var markdown = "# Private Memory handwriting benchmark\n\n\(captures.count) pages; \(report.operatingSystem). Run 0 is a first measured replay per page/configuration, not a cold-start measurement; OS caches may already be warm. Recognition/decision columns use run 1 once per page; warm timing uses runs 1 and 2.\n\n"
        markdown += "| Configuration | Word error rate | Mistakes caught / unresolved | False correct pages / mistakes | Unclear | Worker warm median / p95 seconds |\n|---|---:|---:|---:|---:|---:|\n"
        for name in Set(scores.map(\.configuration)).sorted() {
            let group = scores.filter { $0.configuration == name && $0.run == 1 }
            let wordCount = group.reduce(0) { $0 + $1.words }
            let wordErrors = group.reduce(0) { $0 + $1.wordErrors }
            let times = scores.filter { $0.configuration == name && $0.run > 0 }.map(\.seconds).sorted()
            let timing = MemoryBenchmarkMetrics.latencySummary(times)!
            let unclear = group.reduce(0) { $0 + $1.unclear }
            let unclearRate = Double(unclear) / Double(max(1, group.reduce(0) { $0 + $1.practiceWords }))
            markdown += "| \(name) | \(String(format: "%.1f%%", Double(wordErrors) / Double(max(1, wordCount)) * 100)) | \(group.reduce(0) { $0 + $1.caughtMistakes }) of \(group.reduce(0) { $0 + $1.expectedMistakes }); \(group.reduce(0) { $0 + $1.unresolvedMistakes }) unresolved | \(group.filter(\.falseCorrect).count) / \(group.reduce(0) { $0 + $1.falseCorrectMistakes }) | \(unclear) words (\(String(format: "%.1f%%", unclearRate * 100))) | \(String(format: "%.3f / %.3f", timing.median, timing.p95)) |\n"
        }
        markdown += "\nGround truth is the text shown and human-confirmed at capture, including intentional mistakes. Word error rate counts unit-cost substitutions, omissions and insertions, including split/join errors; it may exceed 100%. JSON retains both passes, configuration flags, per-page uncertainty, independent word errors and practice decisions. Timings include rendering, recognition and practice alignment on the worker, excluding metric calculation and UI presentation. Run 0 is recorded in JSON; warm summary uses runs 1 and 2. These small samples cannot establish a low population false-acceptance rate. Mac/simulator timings do not establish physical Pencil feel or M2 latency. No engine is auto-selected from this report.\n"
        try Data(markdown.utf8).write(to: output.appending(path: "handwriting-benchmark.md"), options: .atomic)
        let attachment = XCTAttachment(string: markdown); attachment.name = "Private handwriting benchmark"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
