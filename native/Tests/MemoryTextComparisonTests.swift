import XCTest

final class MemoryTextComparisonTests: XCTestCase {
    private func compare(_ target: String, _ answer: String) -> MemoryTextComparison.Result {
        MemoryTextComparison.compare(target: target, answer: answer)
    }
    func testPresentationAndOriginalNASBForm() {
        let result = compare("The LORD’s lamp; is bright.", "  the lord's LAMP is\nBRIGHT! ")
        XCTAssertTrue(result.clean)
        XCTAssertEqual(result.target[1].original, "LORD’s")
        XCTAssertEqual(result.target[2].original, "lamp;")
        XCTAssertTrue(compare("red blue", "red, blue").clean)
    }
    func testRepeatsOmissionAndInsertionKeepWordOrder() {
        let omitted = compare("a lamp a lamp a light", "a lamp a light")
        XCTAssertEqual(omitted.target.filter { $0.status == .missing }.count, 2)
        XCTAssertEqual(omitted.matched, 4)
        XCTAssertEqual(omitted.slips, 2)
        let repeated = compare("a lamp a light", "a lamp lamp a light")
        XCTAssertEqual(repeated.matched, 4)
        XCTAssertEqual(repeated.extras.map { $0.word.normalized }, ["lamp"])
        XCTAssertEqual(compare("one two three", "one four three").target.map(\.status), [.matched, .wrong, .matched])
    }
    func testSplitJoinOnlyWhenLettersAreExactlyEqual() {
        XCTAssertGreaterThan(compare("sun light is everywhere", "sunlight is every where").unclear, 0)
        XCTAssertGreaterThan(compare("something good", "some thing good").unclear, 0)
        XCTAssertFalse(compare("something good", "some thinks good").clean)
        XCTAssertFalse(compare("small lamp", "tiny lamp").clean)
    }
    func testJoinedNegationAndWordBoundariesRequireConfirmation() {
        for (target, answer) in [("is not able", "is notable"), ("now here", "nowhere"),
                                 ("nowhere", "now here"), ("we can not go", "we cannot go")] {
            let result = compare(target, answer)
            XCTAssertFalse(result.clean, answer)
            XCTAssertGreaterThan(result.unclear, 0, answer)
            XCTAssertNil(result.suggestedGrade(revealed: false), answer)
        }
        var wrong = MemoryWritingAttempt(target: "is not able")
        wrong.check(MemoryTextComparison.words("is notable"))
        wrong.correctReading(indices: [1], to: "notable")
        XCTAssertGreaterThan(wrong.result!.slips, 0, "confirming the actual different word must make it wrong")
        XCTAssertNotEqual(wrong.suggestedGrade, "good")
        var spacing = MemoryWritingAttempt(target: "something good")
        spacing.check(MemoryTextComparison.words("some thing good"))
        XCTAssertNil(spacing.suggestedGrade)
        spacing.confirmSpacing(indices: [0, 1])
        XCTAssertTrue(spacing.result!.clean)
        XCTAssertEqual(spacing.suggestedGrade, "good")
        var lowConfidence = MemoryWritingAttempt(target: "something")
        lowConfidence.check([.init(original: "some", uncertain: true), .init(original: "thing")])
        lowConfidence.confirmSpacing(indices: [0, 1])
        XCTAssertEqual(lowConfidence.result!.unclear, 1, "spacing confirmation cannot confirm an ambiguous OCR word")
    }
    func testResultsAndFixControlsSurviveModeSelectionAndRepeatedCheck() {
        var attempt = MemoryWritingAttempt(target: "a red lamp shines")
        attempt.select(.handwriting)
        let reading: [MemoryTextComparison.Word] = [.init(original: "a"), .init(original: "blue"), .init(original: "lump", uncertain: true), .init(original: "shines")]
        attempt.check(reading)
        let checked = attempt.result
        for mode in [MemoryInputMode.fullWords, .firstLetters, .handwriting] { attempt.select(mode) }
        XCTAssertEqual(attempt.result, checked)
        XCTAssertEqual(attempt.result?.unclearGroups, [[2]])
        attempt.check(reading)
        attempt.correctReading(at: 2, to: "lamp")
        XCTAssertEqual(attempt.suggestedGrade, "hard")
        let corrected = attempt.result
        attempt.select(.fullWords); attempt.rewrite(); attempt.check(MemoryTextComparison.words("a red lamp shines"))
        attempt.select(.handwriting)
        XCTAssertEqual(attempt.result, corrected, "editing a typed attempt must not discard ink feedback")
        XCTAssertEqual(attempt.suggestedGrade, "hard")
    }
    func testInternalPunctuationCannotSilentlyJoinWords() {
        for (target, answer) in [("nowhere", "now—here"), ("is notable", "is not-able"),
                                 ("nowhere", "now/here"), ("nowhere", "now..here"),
                                 ("now—here", "nowhere")] {
            let result = compare(target, answer)
            XCTAssertFalse(result.clean, answer)
            XCTAssertGreaterThan(result.unclear, 0, answer)
            XCTAssertNil(result.suggestedGrade(revealed: false), answer)
            XCTAssertEqual(result.target.last?.reading, MemoryTextComparison.words(answer).last?.original)

            for mode in [MemoryInputMode.fullWords, .handwriting] {
                var attempt = MemoryWritingAttempt(target: target)
                attempt.select(mode)
                attempt.check(MemoryTextComparison.words(answer))
                XCTAssertNil(attempt.suggestedGrade)
                let index = attempt.reading.count - 1
                attempt.correctReading(at: index, to: attempt.reading[index].original)
                XCTAssertEqual(attempt.result?.target.last?.status, .wrong,
                               "confirming the same different boundary must not accept it")
                XCTAssertNotEqual(attempt.suggestedGrade, "good")
            }
        }
        var corrected = MemoryWritingAttempt(target: "nowhere")
        corrected.select(.handwriting)
        corrected.check(MemoryTextComparison.words("now—here"))
        corrected.correctReading(at: 0, to: "nowhere")
        XCTAssertTrue(corrected.result!.clean)
        XCTAssertEqual(corrected.suggestedGrade, "good", "a corrected OCR boundary is not a recall slip")
        XCTAssertTrue(compare("Nowhere", "“NOWHERE!”").clean)
        XCTAssertTrue(compare("now—here", "now-here").clean, "equivalent existing internal boundaries survive")
        XCTAssertFalse(MemoryTextComparison.compare(target: "lamp", answer: "1-2 lamp", verseNumbers: [12]).clean)
    }
    func testFirstLettersRevealAndFailureHistoryCrossEveryMode() {
        let words = ["a", "red", "lamp", "shines"]
        for origin in MemoryInputMode.allCases {
            var revealed = MemoryWritingAttempt(target: words.joined(separator: " "))
            revealed.select(origin); revealed.reveal()
            for destination in MemoryInputMode.allCases {
                revealed.select(destination)
                if destination == .firstLetters { revealed.observeFirstLetters(words: words, missed: [], done: true) }
                else { revealed.check(MemoryTextComparison.words(words.joined(separator: " "))) }
                XCTAssertEqual(revealed.suggestedGrade, "again", "\(origin) to \(destination)")
            }
            var failed = MemoryWritingAttempt(target: words.joined(separator: " "))
            failed.select(origin)
            if origin == .firstLetters { failed.observeFirstLetters(words: words, missed: [1], done: true) }
            else { failed.check(MemoryTextComparison.words("a blue lamp shines")) }
            for destination in MemoryInputMode.allCases {
                failed.select(destination)
                if destination == .firstLetters { failed.observeFirstLetters(words: words, missed: [], done: true) }
                else { failed.check(MemoryTextComparison.words(words.joined(separator: " "))) }
                XCTAssertEqual(failed.suggestedGrade, "hard", "\(origin) to \(destination)")
            }
        }
        var earlySlip = MemoryWritingAttempt(target: words.joined(separator: " "))
        earlySlip.select(.firstLetters); earlySlip.observeFirstLetters(words: words, missed: [0], done: false)
        earlySlip.select(.fullWords); earlySlip.check(MemoryTextComparison.words(words.joined(separator: " ")))
        XCTAssertEqual(earlySlip.suggestedGrade, "hard", "a checked early first-letter slip cannot disappear on mode change")
    }
    func testNegationsAndWordSwapsAreNeverForgiven() {
        for pair in [("we can go", "we cannot go"), ("we cannot go", "we can go"),
                     ("we do not go", "we do go"), ("never go", "ever go"),
                     ("red blue light", "blue red light"), ("is not bright", "is now bright")] {
            let result = compare(pair.0, pair.1)
            XCTAssertFalse(result.clean, pair.1)
            XCTAssertGreaterThan(result.slips, 0, pair.1)
        }
        XCTAssertTrue(compare("We’re ready", "we're ready").clean)
        XCTAssertFalse(compare("We’re ready", "were ready").clean)
        XCTAssertFalse(compare("don't go", "do go").clean)
    }
    func testWrittenVerseNumbersAreExplicitlyScoped() {
        let result = MemoryTextComparison.compare(target: "red lamp blue lamp", answer: "3 red lamp\n4. blue lamp", verseNumbers: [3, 4])
        XCTAssertTrue(result.clean)
        XCTAssertEqual(compare("bring 3 lamps", "bring 4 lamps").slips, 1)
        XCTAssertFalse(MemoryTextComparison.compare(target: "red lamp", answer: "99 red lamp", verseNumbers: [3]).clean)
    }
    func testUncertaintyNeverBecomesMatchedOrASlip() {
        let result = MemoryTextComparison.compare(target: "red lamp", reading: [.init(original: "red", uncertain: true), .init(original: "lamp")])
        XCTAssertEqual(result.target.map(\.status), [.unclear, .matched])
        XCTAssertEqual(result.slips, 0)
        XCTAssertNil(result.suggestedGrade(revealed: false))
        let extra = MemoryTextComparison.compare(target: "red", reading: [.init(original: "red"), .init(original: "hmm", uncertain: true)])
        XCTAssertEqual(extra.unclear, 1)
        XCTAssertNil(extra.suggestedGrade(revealed: true))
        let split = MemoryTextComparison.compare(target: "sunlight", reading: [.init(original: "sun"), .init(original: "light", uncertain: true)])
        XCTAssertEqual(split.target.first?.status, .unclear)
    }
    /// Invented station instructions: an unrelated opening, a short attempted prefix,
    /// and a much longer unwritten end with distracting common words.
    func testShortAttemptAnchorsWhereItWasWrittenNotOnScatteredShortWords() {
        let target = "Amber trains carry canvas parcels past bright kiosks while night crews wait beside cedar gates and bring fresh maps to the small office near you by dawn."
        for last in ["parcel", "parce"] {
            let result = compare(target, "as to this station carry canvas " + last)
            XCTAssertEqual(result.target[2].status, .matched)
            XCTAssertEqual(result.target[3].status, .matched)
            XCTAssertEqual(result.target[4].status, .wrong)
            XCTAssertEqual(result.target[4].reading, last)
            XCTAssertTrue(result.target.dropFirst(5).allSatisfy { $0.status == .missing })
        }
        let middle = compare(target, "night crews wait beside cedar gates")
        XCTAssertEqual(middle.target.filter { $0.status == .matched }.map(\.index), Array(9...14))
        XCTAssertTrue(middle.extras.isEmpty)
        let swapped = compare("a red lamp shines", "a blue lamp shines")
        XCTAssertEqual(swapped.target[1].status, .wrong, "a different word in place is still shown in place")
        XCTAssertEqual(swapped.target[1].reading, "blue")
    }
    func testNearSpellingsOnly() {
        XCTAssertTrue(MemoryTextComparison.similar("maple", "maples"))
        XCTAssertTrue(MemoryTextComparison.similar("naple", "maples"))
        XCTAssertTrue(MemoryTextComparison.similar("you", "your"))
        XCTAssertTrue(MemoryTextComparison.similar("officc", "office"))
        XCTAssertFalse(MemoryTextComparison.similar("as", "grace"))
        XCTAssertFalse(MemoryTextComparison.similar("can", "cannot"))
        XCTAssertFalse(MemoryTextComparison.similar("", "a"))
        XCTAssertFalse(compare("we cannot go", "we can go").clean, "similar spellings only pair words; they never match")
    }
    func testNoTruncatedInputCanBeClean() {
        let result = compare("lamp", Array(repeating: "lamp", count: 1030).joined(separator: " "))
        XCTAssertFalse(result.clean)
        XCTAssertEqual(result.extras.count, 1029)
        XCTAssertFalse(compare("", "").clean)
    }
    func testGradeThresholdsAndReveal() {
        XCTAssertEqual(compare("a red lamp shines", "a red lamp shines").suggestedGrade(revealed: false), "good")
        XCTAssertEqual(compare("a red lamp shines", "a blue lamp shines").suggestedGrade(revealed: false), "hard")
        XCTAssertEqual(compare("a red lamp shines", "a blue light fades").suggestedGrade(revealed: false), "again")
        XCTAssertEqual(compare("a red lamp shines", "a red lamp shines").suggestedGrade(revealed: true), "again")
    }
    func testFirstCheckedAttemptSurvivesRetryAndReveal() {
        var attempt = MemoryWritingAttempt(target: "a red lamp shines")
        attempt.check(MemoryTextComparison.words("a blue lamp shines"))
        XCTAssertEqual(attempt.suggestedGrade, "hard")
        attempt.rewrite()
        attempt.check(MemoryTextComparison.words("a red lamp shines"))
        XCTAssertTrue(tryUnwrap(attempt.result).clean)
        XCTAssertEqual(attempt.suggestedGrade, "hard")
        attempt.reveal()
        XCTAssertEqual(attempt.suggestedGrade, "again")
        var early = MemoryWritingAttempt(target: "red lamp")
        early.reveal()
        XCTAssertEqual(early.suggestedGrade, "again")
    }
    func testFixReadingChangesFirstUnclearWithoutForgivingConfirmedSlip() {
        var attempt = MemoryWritingAttempt(target: "a red lamp shines")
        attempt.check([.init(original: "a"), .init(original: "blue"), .init(original: "lump", uncertain: true), .init(original: "shines")])
        XCTAssertNil(attempt.suggestedGrade)
        attempt.correctReading(at: 2, to: "lamp")
        XCTAssertEqual(attempt.suggestedGrade, "hard")
        attempt.correctReading(at: 1, to: "red")
        XCTAssertEqual(attempt.result?.slips, 1, "confirmed recall mistakes cannot use the OCR correction route")
        attempt.rewrite()
        attempt.check([.init(original: "a"), .init(original: "red", uncertain: true), .init(original: "lamp"), .init(original: "shines")])
        attempt.correctReading(at: 1, to: "red")
        XCTAssertEqual(attempt.suggestedGrade, "hard", "a second attempt cannot rewrite the first result")
    }
    func testDoubtfulMatchesPassButUncertainExtraExistenceNeedsConfirmation() {
        var attempt = MemoryWritingAttempt(target: "red lamp")
        attempt.select(.handwriting)
        attempt.check([.init(original: "red", doubtful: true), .init(original: "lamp"),
                       .init(original: "maybe", doubtful: true, presenceDoubtful: true,
                             alternatives: [.init(offset: 0, originals: ["maybe"], replacement: [])])])
        XCTAssertEqual(attempt.result?.unclear, 1)
        XCTAssertEqual(attempt.result?.slips, 0)
        XCTAssertEqual(attempt.result?.unclearGroups, [[2]])
        XCTAssertNil(attempt.suggestedGrade)
        XCTAssertEqual(attempt.result?.target[0].status, .matched)
        attempt.correctReading(at: 2, to: "maybe")
        XCTAssertEqual(attempt.result?.unclear, 0)
        XCTAssertEqual(attempt.result?.slips, 1, "confirmed extra stays a recall slip")
        XCTAssertEqual(attempt.suggestedGrade, "hard")
    }
    func testRepeatedCheckPreservesCorrectionsIncludingChangedWordCount() {
        var attempt = MemoryWritingAttempt(target: "a sunlight lamp")
        attempt.select(.handwriting)
        let original: [MemoryTextComparison.Word] = [.init(original: "a"),
            .init(original: "sun", uncertain: true), .init(original: "light", uncertain: true), .init(original: "lamp")]
        attempt.check(original)
        let group = attempt.result!.unclearGroups.first!
        attempt.correctReading(indices: group, to: "sunlight")
        let first = attempt.firstResult
        let reading = attempt.reading
        attempt.check(original)
        XCTAssertEqual(attempt.reading, reading, "unchanged ink cannot reset a human correction")
        XCTAssertEqual(attempt.result, first)
        XCTAssertEqual(attempt.suggestedGrade, "good")
        attempt.rewrite(); attempt.check([.init(original: "a"), .init(original: "sunlight", uncertain: true), .init(original: "lamp")])
        attempt.correctReading(at: 1, to: "moonlight")
        XCTAssertEqual(attempt.firstResult, first, "a retry correction cannot rewrite first-attempt history")
    }
    func testSpacingConfirmationIncludesInternalBoundariesButNotDifferentLetters() {
        var spacing = MemoryWritingAttempt(target: "nowhere")
        spacing.check(MemoryTextComparison.words("now-here"))
        XCTAssertEqual(spacing.result?.spacingGroups, [[0]])
        spacing.confirmSpacing(indices: [0])
        XCTAssertTrue(spacing.result!.clean)
        var spelling = MemoryWritingAttempt(target: "red lamp")
        spelling.check([.init(original: "red", doubtful: true), .init(original: "lump", doubtful: true,
            alternatives: [.init(offset: 0, originals: ["lump"], replacement: ["lamp"])])])
        XCTAssertEqual(spelling.result?.spacingGroups, [])
        spelling.confirmSpacing(indices: [1])
        XCTAssertEqual(spelling.result?.unclear, 1)
        XCTAssertNil(spelling.suggestedGrade)
    }
    func testWorkerResultForAnotherModeCannotBecomeTheFirstCheck() {
        var attempt = MemoryWritingAttempt(target: "a red lamp")
        attempt.select(.handwriting)
        let old = MemoryTextComparison.words("a blue lamp")
        attempt.select(.fullWords)
        attempt.check(old, from: .handwriting)
        XCTAssertNil(attempt.firstResult, "mode selection precedes SwiftUI onChange cancellation")
        XCTAssertNil(attempt.result)
        attempt.check(MemoryTextComparison.words("a red lamp"), from: .fullWords)
        XCTAssertEqual(attempt.suggestedGrade, "good")
        attempt.select(.handwriting)
        attempt.check(old, from: .fullWords)
        XCTAssertNil(attempt.result)
        XCTAssertEqual(attempt.suggestedGrade, "good")
    }
    func testTieBreakingAndRewardsCannotConsumeOrReorderWords() {
        for _ in 0..<3 {
            let result = compare("red lamp red lamp", "red lamp")
            XCTAssertEqual(result.target.map(\.status), [.matched, .matched, .missing, .missing])
            XCTAssertEqual(result.target.prefix(2).map(\.inputIndices), [[0], [1]])
        }
        let result = compare("a blue lamp shines", "a red lamp shines")
        XCTAssertEqual(result.target.map(\.status), [.matched, .wrong, .matched, .matched])
        XCTAssertEqual(result.target[1].reading, "red")
        XCTAssertTrue(result.extras.isEmpty)
        XCTAssertFalse(compare("red red lamp", "red lamp").clean)
    }
    private func tryUnwrap(_ result: MemoryTextComparison.Result?) -> MemoryTextComparison.Result {
        XCTAssertNotNil(result); return result!
    }
}
