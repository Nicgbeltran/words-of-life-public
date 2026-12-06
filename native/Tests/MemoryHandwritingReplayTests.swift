import Foundation
import XCTest

/// Recorded Vision output from invented text only. No Vision, fonts, private ink,
/// or expected-word vocabulary is needed to replay the production checking path.
final class MemoryHandwritingReplayTests: XCTestCase {
    private struct Page: Decodable {
        let font: String
        let kind: String
        let written: String
        let corrected: [[MemoryRecognition.Candidate]]
        let raw: [[MemoryRecognition.Candidate]]
    }
    private func fixture(_ name: String) throws -> Data {
        let bundled = Bundle(for: Self.self).url(forResource: name, withExtension: "json")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/MemoryHandwriting/\(name).json")
        return try Data(contentsOf: bundled ?? source)
    }
    func testRecordedFontPagesAreCleanOrReportTheActualMistake() throws {
        let target = try XCTUnwrap(JSONDecoder().decode([String: String].self, from: fixture("target"))["target"])
        let pages = try JSONDecoder().decode([Page].self, from: fixture("vision-font-readings"))
        let kinds: Set<String> = ["correct", "omission", "changed-word", "negation-added", "swapped", "extra-word", "repetition", "plural"]
        XCTAssertEqual(Set(pages.map(\.font)), ["Bradley Hand", "Noteworthy-Light", "Snell Roundhand", "Chalkboard"])
        XCTAssertEqual(pages.count, 32)
        for font in Set(pages.map(\.font)) {
            XCTAssertEqual(Set(pages.filter { $0.font == font }.map(\.kind)), kinds)
        }
        for page in pages {
            let label = "\(page.font)/\(page.kind)"
            let words = MemoryRecognition.pageWords(from: page.corrected, verification: page.raw)
            let result = MemoryTextComparison.compare(target: target, reading: words)
            // Exact counts ensure no recorded slip is quietly traded for noisy Fix buttons.
            let matched = ["omission", "changed-word", "swapped", "plural"].contains(page.kind) ? 16 : 17
            let slips = page.kind == "correct" ? 0 : page.kind == "swapped" ? 2 : 1
            XCTAssertEqual(result.matched, matched, label)
            XCTAssertEqual(result.slips, slips, label)
            XCTAssertEqual(result.unclear, 0, label)
            XCTAssertEqual(result.suggestedGrade(revealed: false), page.kind == "correct" ? "good" : "hard", label)
            switch page.kind {
            case "correct":
                XCTAssertTrue(result.clean, label)
                XCTAssertEqual(MemoryTextComparison.words(page.written).map(\.normalized), MemoryTextComparison.words(target).map(\.normalized))
            case "omission": XCTAssertEqual(result.target[12].status, .missing, label)
            case "changed-word":
                XCTAssertEqual(result.target[2].status, .wrong, label)
                XCTAssertEqual(result.target[2].reading, "light", label)
            case "plural":
                XCTAssertEqual(result.target[6].status, .wrong, label)
                XCTAssertEqual(result.target[6].reading, "hearts", label)
            case "swapped":
                XCTAssertEqual(result.target[6].status, .missing, label)
                XCTAssertEqual(result.extras.map { $0.word.normalized }, ["heart"], label)
            default:
                let extra = ["negation-added": "not", "extra-word": "very", "repetition": "soon"][page.kind]
                XCTAssertEqual(result.extras.map { $0.word.normalized }, [try XCTUnwrap(extra)], label)
                XCTAssertFalse(result.extras[0].requiresConfirmation, label)
            }
            print("Memory replay: \(label) matched=\(result.matched) slips=\(result.slips) unclear=\(result.unclear)")
        }
    }
    func testUnrelatedOpeningAndPluralNearMissAreSlipsAndSuggestAgain() {
        let target = "Please prepare your minds for a puzzle beside the painted window at noon"
        let corrected: [[MemoryRecognition.Candidate]] = [
            [.init(text: "as to celebration", confidence: 1), .init(text: "asto celabration", confidence: 1)],
            [.init(text: "prepare your mind", confidence: 1)]]
        let raw: [[MemoryRecognition.Candidate]] = [[.init(text: "as to celebration", confidence: 1)],
                                                   [.init(text: "prepare your nind", confidence: 1)]]
        var attempt = MemoryWritingAttempt(target: target)
        attempt.select(.handwriting)
        attempt.check(MemoryRecognition.pageWords(from: corrected, verification: raw))
        let result = attempt.result!
        XCTAssertEqual(result.target[1].status, .matched)
        XCTAssertEqual(result.target[2].status, .matched)
        XCTAssertEqual(result.target[3].status, .wrong)
        XCTAssertEqual(result.target[3].reading, "mind")
        XCTAssertEqual(result.matched, 2)
        XCTAssertEqual(result.unclear, 0)
        XCTAssertTrue(result.unclearGroups.isEmpty)
        XCTAssertTrue(result.extras.contains { $0.word.normalized == "as" })
        XCTAssertTrue(result.extras.contains { $0.word.normalized == "to" })
        XCTAssertTrue(result.extras.allSatisfy { !$0.requiresConfirmation })
        XCTAssertEqual(attempt.suggestedGrade, "again")
        let first = attempt.firstResult
        attempt.correctReading(at: 5, to: "minds")
        XCTAssertEqual(attempt.firstResult, first, "a confirmed slip has no Fix route")
    }
    func testOnlyVerdictChangingAlternativeSpellingsRequireFix() {
        let corrected: [[MemoryRecognition.Candidate]] = [[.init(text: "a naple desk", confidence: 1)]]
        let raw: [[MemoryRecognition.Candidate]] = [[.init(text: "a naple desk", confidence: 1), .init(text: "a maple desk", confidence: 1)]]
        let words = MemoryRecognition.pageWords(from: corrected, verification: raw)
        XCTAssertEqual(MemoryTextComparison.compare(target: "a maple desk", reading: words).target[1].status, .unclear,
                       "evidence found only in a raw alternative must survive")
        XCTAssertEqual(MemoryTextComparison.compare(target: "a cedar desk", reading: words).target[1].status, .wrong)
        XCTAssertTrue(MemoryTextComparison.compare(target: "a naple desk", reading: words).clean,
                      "ordinary alternate spellings never block an exact top reading")
        var attempt = MemoryWritingAttempt(target: "a maple desk")
        attempt.check(words)
        XCTAssertNil(attempt.suggestedGrade)
        attempt.correctReading(at: 1, to: "naple")
        XCTAssertEqual(attempt.result?.target[1].status, .wrong)
        XCTAssertEqual(attempt.suggestedGrade, "hard", "confirming the top keeps the slip in first-attempt history")
    }
    func testAlternativeSplitJoinCanChangeWrongToUnclearButNeverToMatched() {
        let words = MemoryRecognition.words(from: [.init(text: "a sunbeam desk", confidence: 1),
                                                   .init(text: "a sun beem desk", confidence: 1)])
        let result = MemoryTextComparison.compare(target: "a sunbeem desk", reading: words)
        XCTAssertEqual(result.target[1].status, .unclear)
        XCTAssertEqual(result.target[1].reading, "sunbeam")
        XCTAssertEqual(result.matched, 2)
        XCTAssertEqual(MemoryTextComparison.compare(target: "a cedar desk", reading: words).target[1].status, .wrong)
    }
    func testMeaningDoubtBlocksMatchesButDoesNotHideAnUnrelatedWrongWord() {
        let words = MemoryRecognition.words(from: [.init(text: "we can move", confidence: 1),
                                                   .init(text: "we cannot move", confidence: 1)])
        for target in ["we can move", "we cannot move"] {
            XCTAssertEqual(MemoryTextComparison.compare(target: target, reading: words).target[1].status, .unclear)
        }
        XCTAssertEqual(MemoryTextComparison.compare(target: "we could move", reading: words).target[1].status, .wrong)
        let poor = MemoryRecognition.words(from: [.init(text: "we can move", confidence: 0.49)])
        XCTAssertEqual(MemoryTextComparison.compare(target: "we could move", reading: poor).target[1].status, .unclear,
                       "poor primary confidence is strict even if no candidate matches")
    }
    func testExtraRemovalIsRelevantButRespacingUnrelatedExtrasIsNot() {
        for alternative in ["asto red", "as-to red", "asti red"] {
            let words = MemoryRecognition.words(from: [.init(text: "as to red", confidence: 1), .init(text: alternative, confidence: 1)])
            let result = MemoryTextComparison.compare(target: "red", reading: words)
            XCTAssertEqual(result.matched, 1)
            XCTAssertEqual(result.slips, 2)
            XCTAssertEqual(result.unclear, 0)
        }
        let words = MemoryRecognition.words(from: [.init(text: "odd red", confidence: 1), .init(text: "red", confidence: 1)])
        let result = MemoryTextComparison.compare(target: "red lamp", reading: words)
        XCTAssertTrue(result.extras.first!.requiresConfirmation, "an omitted extra is uncertain despite an unrelated missing suffix")
        XCTAssertEqual(result.slips, 1)
        XCTAssertEqual(result.unclear, 1)
    }
    func testFixWithChangedWordCountPreservesLaterAlternativeCoordinates() {
        let words = MemoryRecognition.words(from: [.init(text: "sun light naple desk", confidence: 1),
                                                   .init(text: "sunlight maple desk", confidence: 1)])
        var attempt = MemoryWritingAttempt(target: "sunlight maple desk")
        attempt.check(words)
        XCTAssertEqual(attempt.result?.unclearGroups, [[0, 1], [2]])
        attempt.correctReading(indices: [0, 1], to: "sunlight")
        XCTAssertEqual(attempt.result?.unclearGroups, [[1]])
        attempt.correctReading(at: 1, to: "maple")
        XCTAssertTrue(attempt.result!.clean)
        XCTAssertTrue(attempt.firstResult!.clean)
        attempt.check(words)
        XCTAssertTrue(attempt.result!.clean, "repeat Check retains confirmed readings")

        let adjacent = MemoryRecognition.words(from: [.init(text: "naple lemp", confidence: 1),
                                                       .init(text: "maple lamp", confidence: 1)])
        var separate = MemoryWritingAttempt(target: "maple lamp")
        separate.check(adjacent)
        separate.correctReading(at: 0, to: "naple")
        XCTAssertEqual(separate.result?.target[0].status, .wrong,
                       "a confirmed top cannot be doubted again by overlapping group evidence")
        XCTAssertEqual(separate.result?.target[1].status, .unclear,
                       "confirming its neighbor cannot erase a genuine spelling alternative")
        separate.correctReading(at: 1, to: "lamp")
        XCTAssertEqual(separate.result?.target[0].status, .wrong)
        XCTAssertEqual(separate.result?.target[1].status, .matched)
        XCTAssertEqual(separate.suggestedGrade, "hard")
    }
}
