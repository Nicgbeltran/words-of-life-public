import PencilKit
import XCTest
#if os(iOS)
import UIKit
#else
import AppKit
#endif

final class MemoryHandwritingRecognitionTests: XCTestCase {
    func testAlternativesRemainUnclearEvenWhenExpectedAnswerIsOneOfThem() {
        let words = MemoryRecognition.words(from: [.init(text: "we can go", confidence: 0.98), .init(text: "we cannot go", confidence: 0.95)])
        let result = MemoryTextComparison.compare(target: "we cannot go", reading: words)
        XCTAssertEqual(words[1].original, "can")
        XCTAssertEqual(result.target[1].status, .unclear)
        XCTAssertEqual(result.matched, 2)
        XCTAssertNil(result.suggestedGrade(revealed: false))
        let weakAlternative = MemoryRecognition.words(from: [.init(text: "we can go", confidence: 0.99), .init(text: "we cannot go", confidence: 0.1)])
        XCTAssertTrue(weakAlternative[1].doubtful, "no uncalibrated confidence margin may silently discard a wrong reading")
        XCTAssertEqual(MemoryTextComparison.compare(target: "we cannot go", reading: weakAlternative).target[1].status, .unclear)
        XCTAssertTrue(MemoryRecognition.words(from: [.init(text: "red lamp", confidence: 0.4)]).allSatisfy(\.uncertain))
        XCTAssertTrue(MemoryRecognition.words(from: [.init(text: "red lamp", confidence: 0.99), .init(text: "red lamp extra", confidence: 0.98)]).last!.doubtful)
    }
    func testAlternativeSpellingAndRespacingOnlyFlagAffectedWords() {
        let words = MemoryRecognition.words(from: [.init(text: "keep your lamp", confidence: 1),
                                                   .init(text: "keep you lamp", confidence: 1),
                                                   .init(text: "keepyour lamp", confidence: 1)])
        XCTAssertEqual(words.map(\.doubtful), [true, true, false])
        let result = MemoryTextComparison.compare(target: "keep your lamp", reading: words)
        XCTAssertTrue(result.clean)
        XCTAssertEqual(result.suggestedGrade(revealed: false), "good")
        let mismatch = MemoryTextComparison.compare(target: "keep thy lamp", reading: words)
        XCTAssertEqual(mismatch.target[1].status, .wrong)
        XCTAssertEqual(mismatch.suggestedGrade(revealed: false), "hard")
        let middling = MemoryRecognition.words(from: [.init(text: "red lamp", confidence: 0.5)])
        XCTAssertTrue(middling.allSatisfy(\.doubtful))
        XCTAssertTrue(MemoryTextComparison.compare(target: "red lamp", reading: middling).clean)
    }
    func testCountChangingAlternativesCannotPassBoundaryTrapsInEitherDirection() {
        for (one, two) in [("is notable today", "is not able today"), ("nowhere today", "now here today"),
                                        ("maybe today", "may be today"), ("apart today", "a part today"),
                                        ("everyday tasks", "every day tasks")] {
            for (primary, alternative) in [(one, two), (two, one)] {
                let words = MemoryRecognition.words(from: [.init(text: primary, confidence: 1), .init(text: alternative, confidence: 1)])
                var attempt = MemoryWritingAttempt(target: primary)
                attempt.select(.handwriting); attempt.check(words)
                XCTAssertFalse(attempt.result!.clean)
                XCTAssertNil(attempt.suggestedGrade)
                XCTAssertEqual(attempt.result?.target.last?.status, .matched, "unchanged suffix stays usable")
                for group in attempt.result!.unclearGroups.reversed() {
                    attempt.correctReading(indices: group, to: group.map { words[$0].original }.joined(separator: " "))
                }
                XCTAssertTrue(attempt.result!.clean, "only human confirmation resolves the ambiguity")
            }
        }
    }
    func testOrdinaryCorrectedAndRawSpellingDisagreementDoesNotRejectAnExactTopReading() {
        let corrected = MemoryRecognition.words(from: [.init(text: "a maple desk", confidence: 1)])
        let raw = MemoryRecognition.words(from: [.init(text: "a naple desk", confidence: 1)])
        let checked = MemoryRecognition.checking(corrected, against: raw)
        XCTAssertEqual(checked.map(\.original), ["a", "maple", "desk"])
        XCTAssertEqual(checked.map(\.doubtful), [false, true, false])
        XCTAssertTrue(MemoryTextComparison.compare(target: "a maple desk", reading: checked).clean)
        XCTAssertEqual(MemoryTextComparison.compare(target: "a cedar desk", reading: checked).target[1].status, .wrong)
        XCTAssertTrue(MemoryTextComparison.compare(target: "a maple desk", reading: MemoryRecognition.checking(corrected, against: corrected)).clean)
        let negated = MemoryRecognition.checking(MemoryTextComparison.words("we can go"), against: MemoryTextComparison.words("we cannot go"))
        XCTAssertNil(MemoryTextComparison.compare(target: "we can go", reading: negated).suggestedGrade(revealed: false))
        XCTAssertTrue(MemoryRecognition.checking(corrected, against: []).allSatisfy(\.requiresConfirmation), "an absent raw token leaves its existence doubtful if it becomes an extra")
    }
    func testCorrectPrintWithNoisySpellingsAndRespacingsIsCleanAndGood() {
        let written = "Keep your lamp burning and your desk ready for the courier comes soon to all who wait."
        let noisy = "Kee your amp burring and your desk ready for the courier comes son to all who wat."
        let joined = "Keepyour lampburning andyour desk ready for the courier comes soonto all who wait."
        let corrected: [[MemoryRecognition.Candidate]] = [[.init(text: written, confidence: 1),
            .init(text: noisy, confidence: 1), .init(text: joined, confidence: 1)]]
        let raw: [[MemoryRecognition.Candidate]] = [[.init(text: noisy, confidence: 1), .init(text: joined, confidence: 1)]]
        for words in [MemoryRecognition.pageWords(from: corrected), MemoryRecognition.pageWords(from: corrected, verification: raw)] {
            let result = MemoryTextComparison.compare(target: written, reading: words)
            XCTAssertEqual(result.matched, 17)
            XCTAssertEqual(result.slips, 0)
            XCTAssertEqual(result.unclear, 0)
            XCTAssertEqual(result.suggestedGrade(revealed: false), "good")
        }
    }
    func testEveryListedNegationAndContractionIsProtectedInBothDirections() {
        let negatives = ["not", "no", "nor", "never", "none", "nothing", "neither", "nobody", "nowhere", "cannot", "can't", "don't", "wouldn't", "isn’t"]
        for negative in negatives {
            let affirmative = "red lamps glow", negated = "red " + negative + " lamps glow"
            for (top, alternative) in [(affirmative, negated), (negated, affirmative)] {
                // Adversarial: top equals the expected answer, but an alternative records
                // the opposite recall. Confidence must not hide that evidence.
                let words = MemoryRecognition.pageWords(from: [[.init(text: top, confidence: 1), .init(text: alternative, confidence: 0.1)]])
                let result = MemoryTextComparison.compare(target: top, reading: words)
                XCTAssertGreaterThan(result.unclear, 0, negative)
                XCTAssertFalse(result.clean, negative)
                XCTAssertNil(result.suggestedGrade(revealed: false), negative)
            }
        }
        for pair in [("can", "cannot"), ("can", "can't"), ("do", "don't"), ("will", "won't"),
                     ("can", "cant"), ("do", "dont"), ("will", "wont"), ("could", "couldnt")] {
            for (top, alternative) in [(pair.0, pair.1), (pair.1, pair.0)] {
                let text = "we " + top + " move"
                let words = MemoryRecognition.words(from: [.init(text: text, confidence: 1), .init(text: "we " + alternative + " move", confidence: 1)])
                XCTAssertEqual(MemoryTextComparison.compare(target: text, reading: words).target[1].status, .unclear)
            }
        }
    }
    func testRawAlternativeMeaningEvidenceSurvivesAnAgreeingRawTop() {
        let corrected: [[MemoryRecognition.Candidate]] = [[.init(text: "we can move", confidence: 1)]]
        for alternatives in ["we cannot move", "we can not move", "we can't move"] {
            let raw: [[MemoryRecognition.Candidate]] = [[.init(text: "we can move", confidence: 1), .init(text: alternatives, confidence: 1)]]
            let result = MemoryTextComparison.compare(target: "we can move", reading: MemoryRecognition.pageWords(from: corrected, verification: raw))
            XCTAssertGreaterThan(result.unclear, 0, alternatives)
            XCTAssertFalse(result.clean, alternatives)
            XCTAssertNil(result.suggestedGrade(revealed: false))
        }
        let boundary = MemoryRecognition.pageWords(from: [[.init(text: "wait nowhere", confidence: 1)]],
            verification: [[.init(text: "wait nowhere", confidence: 1), .init(text: "wait now here", confidence: 1)]])
        XCTAssertEqual(MemoryTextComparison.compare(target: "wait nowhere", reading: boundary).target[1].status, .unclear)
    }
    func testActualOmissionChangedWordNegationSwapExtraAndRepetitionNeverPass() {
        let target = "carry the red lamp past the quiet desk"
        let mistakes = [
            "carry the lamp past the quiet desk", // omitted word
            "carry the blue lamp past the quiet desk", // changed word
            "carry the lamp red past the quiet desk", // swap
            "carry the red lamp slowly past the quiet desk", // extra
            "carry the red lamp lamp past the quiet desk" // repetition
        ]
        var cases = mistakes.map { (target, $0) }
        cases += [("we can move", "we cannot move"), ("we cannot move", "we can move"),
                  ("we do move", "we do not move"), ("we do not move", "we do move")]
        for (expected, actual) in cases {
            let words = MemoryRecognition.pageWords(from: [[.init(text: actual, confidence: 1)]],
                verification: [[.init(text: actual, confidence: 1)]])
            let result = MemoryTextComparison.compare(target: expected, reading: words)
            XCTAssertFalse(result.clean, actual)
            XCTAssertGreaterThan(result.slips, 0, actual)
            XCTAssertNotEqual(result.suggestedGrade(revealed: false), "good", actual)
            for word in result.target where word.status == .matched {
                XCTAssertEqual(MemoryTextComparison.normalize(word.reading), MemoryTextComparison.normalize(word.original))
            }
        }
    }
    func testExtraExistenceIsSeparateFromItsSpellingAndMeaning() {
        for alternative in ["red amp", "red lamp"] {
            let words = MemoryRecognition.words(from: [.init(text: "red lamp", confidence: 1), .init(text: alternative, confidence: 1)])
            let result = MemoryTextComparison.compare(target: "red", reading: words)
            XCTAssertEqual(result.slips, 1, "both readings contain a separate extra word")
            XCTAssertEqual(result.unclear, 0)
        }
        let stillExtra = MemoryRecognition.words(from: [.init(text: "red lamp", confidence: 1), .init(text: "redlamp", confidence: 1)])
        XCTAssertEqual(MemoryTextComparison.compare(target: "red", reading: stillExtra).slips, 1,
                       "absorption into another wrong word does not resolve a slip")
        XCTAssertEqual(MemoryTextComparison.compare(target: "red", reading: stillExtra).unclear, 0)
        for alternative in ["red"] {
            var attempt = MemoryWritingAttempt(target: "red")
            attempt.check(MemoryRecognition.words(from: [.init(text: "red lamp", confidence: 1), .init(text: alternative, confidence: 1)]))
            XCTAssertEqual(attempt.result?.slips, 0)
            XCTAssertEqual(attempt.result?.unclear, 1)
            XCTAssertEqual(attempt.result?.unclearGroups, [[1]])
            attempt.correctReading(at: 1, to: "lamp")
            XCTAssertEqual(attempt.result?.slips, 1)
            XCTAssertEqual(attempt.suggestedGrade, "hard")
        }
        let repeated = MemoryRecognition.words(from: [.init(text: "red lamp lamp", confidence: 1), .init(text: "red lamp", confidence: 1)])
        let repetition = MemoryTextComparison.compare(target: "red lamp", reading: repeated)
        XCTAssertFalse(repetition.clean)
        XCTAssertEqual(repetition.unclear, 1, "either identical occurrence could be the absent extra")
        XCTAssertEqual(repetition.slips, 0)
        let negative = MemoryRecognition.words(from: [.init(text: "red never", confidence: 1), .init(text: "red none", confidence: 1)])
        XCTAssertEqual(MemoryTextComparison.compare(target: "red", reading: negative).slips, 1, "an agreed extra exists even if its precise meaning is unresolved")
    }
    func testDefaultReaderUsesGeneralSpellingCorrectionWithoutTheVerse() {
        let reader = VisionMemoryHandwritingEngine.Configuration()
        XCTAssertTrue(reader.accurate)
        XCTAssertTrue(reader.languageCorrection)
        XCTAssertTrue(reader.customWords.isEmpty, "the verse's own words never bias the reading")
        XCTAssertTrue(reader.verifyWithoutCorrection)
        let configurations = VisionMemoryHandwritingEngine.Configuration.benchmark(words: ["lamp"])
        XCTAssertEqual(Set(configurations.map(\.name)).count, 5)
        let fast = configurations.first { $0.name == "fast-unbiased" }!
        XCTAssertFalse(fast.languageCorrection, "the old fast-unbiased benchmark accidentally enabled correction")
        XCTAssertFalse(fast.verifyWithoutCorrection)
        XCTAssertTrue(VisionMemoryHandwritingEngine.Configuration.benchmark(words: ["lamp"]).contains { !$0.languageCorrection && $0.accurate })
    }
    func testTallPageBandsAreBoundedAndCoverEntirePage() throws {
        let bands = MemoryInkRenderer.bands(for: CGRect(x: 20, y: 20, width: 940, height: 5900), page: CGRect(x: 0, y: 0, width: 1000, height: 6000))
        XCTAssertGreaterThan(bands.count, 1)
        XCTAssertLessThanOrEqual(bands.first!.minY, 20)
        XCTAssertGreaterThanOrEqual(bands.last!.maxY, 5920)
        for band in bands {
            let image = try XCTUnwrap(MemoryInkRenderer.render([], band: band))
            XCTAssertLessThanOrEqual(image.width, 2200)
            XCTAssertLessThanOrEqual(image.height, 2200)
        }
    }
    func testInternalBoundaryAlternativesRequireReadingConfirmation() {
        for (target, alternative, index) in [("nowhere", "now—here", 0), ("is notable", "is not-able", 1)] {
            let words = MemoryRecognition.words(from: [.init(text: target, confidence: 0.99),
                                                       .init(text: alternative, confidence: 0.98)])
            XCTAssertEqual(words[index].original, MemoryTextComparison.words(target)[index].original)
            XCTAssertTrue(words[index].requiresConfirmation, alternative)
            var attempt = MemoryWritingAttempt(target: target)
            attempt.select(.handwriting)
            attempt.check(words)
            XCTAssertEqual(attempt.result?.target[index].status, .unclear)
            XCTAssertNil(attempt.suggestedGrade)
            attempt.correctReading(at: index, to: words[index].original)
            XCTAssertTrue(attempt.result!.clean, "the actual reading can be confirmed")
            XCTAssertEqual(attempt.suggestedGrade, "good")

            let reverse = MemoryRecognition.words(from: [.init(text: alternative, confidence: 0.99),
                                                         .init(text: target, confidence: 0.98)])
            XCTAssertTrue(reverse[index].requiresConfirmation)
            var wrong = MemoryWritingAttempt(target: target)
            wrong.select(.handwriting); wrong.check(reverse)
            XCTAssertNil(wrong.suggestedGrade)
            wrong.correctReading(at: index, to: reverse[index].original)
            XCTAssertEqual(wrong.result?.target[index].status, .wrong)
            XCTAssertNotEqual(wrong.suggestedGrade, "good", "confirmation cannot accept the actual different spelling")
        }
        let presentation = MemoryRecognition.words(from: [.init(text: "We're nowhere.", confidence: 0.99),
                                                          .init(text: "“WE’RE” NOWHERE!", confidence: 0.98)])
        XCTAssertFalse(presentation.contains(where: { (word: MemoryTextComparison.Word) in word.uncertain }))
        let sameBoundary = MemoryRecognition.words(from: [.init(text: "now-here", confidence: 0.99),
                                                         .init(text: "now—here", confidence: 0.98)])
        XCTAssertFalse(sameBoundary[0].uncertain, "equivalent boundaries are not alternative words")
    }
    func testRendererKeepsErasedInkOutOfTheImage() throws {
        let points = [CGPoint(x: 10, y: 50), CGPoint(x: 180, y: 50)].enumerated().map { (index: Int, location: CGPoint) in
            PKStrokePoint(location: location, timeOffset: Double(index), size: CGSize(width: 3, height: 3),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        var stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))
        #if os(iOS)
        stroke.mask = UIBezierPath(rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        #else
        stroke.mask = NSBezierPath(rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        #endif
        let image = try XCTUnwrap(MemoryInkRenderer.render([stroke], band: CGRect(x: 0, y: 0, width: 200, height: 100)))
        let bytes = try XCTUnwrap(image.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(bytes))
        let row = image.height / 2
        XCTAssertLessThan(pixels[row * image.bytesPerRow + 90], 100, "visible ink stays black")
        XCTAssertEqual(pixels[row * image.bytesPerRow + 450], 255, "masked ink stays erased")
    }
    func testTwiceErasedFixturePixelsStayErasedIncludingTransformedStrokes() throws {
        let file = Bundle(for: Self.self).url(forResource: "pencilkit-dashed-erased-twice", withExtension: "pkdrawing")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appending(path: "../../tests/fixtures/pencilkit-dashed-erased-twice.pkdrawing").standardizedFileURL
        let drawing = try PKDrawing(data: Data(contentsOf: file))
        XCTAssertEqual(drawing.strokes.count, 23)
        let liar = try XCTUnwrap(drawing.strokes.first { ($0.mask?.bounds.minX ?? 0) > 690 })
        XCTAssertEqual(liar.maskedPathRanges.first?.lowerBound ?? 1, 0, accuracy: 0.01)
        let band = CGRect(x: 180, y: drawing.bounds.minY - 8, width: 600, height: drawing.bounds.height + 16)
        for transform in [CGAffineTransform.identity, CGAffineTransform(translationX: 120, y: 80).scaledBy(x: 1.25, y: 1.5)] {
            let strokes = drawing.strokes.map { (original: PKStroke) -> PKStroke in
                var moved = original; moved.transform = transform; return moved
            }
            let region = band.applying(transform)
            let image = try XCTUnwrap(MemoryInkRenderer.render(strokes, band: region))
            let data = try XCTUnwrap(image.dataProvider?.data)
            let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
            let scale = min(3, 2200 / max(region.width, region.height))
            func minimumGray(_ originalX: CGFloat) -> UInt8 {
                let x = CGPoint(x: originalX, y: 0).applying(transform).x
                let column = Int(((x - region.minX) * scale).rounded())
                var minimum: UInt8 = 255
                for row in 0..<image.height {
                    for at in max(0, column - 1)...min(image.width - 1, column + 1) {
                        minimum = min(minimum, bytes[row * image.bytesPerRow + at])
                    }
                }
                return minimum
            }
            for x: CGFloat in [195, 525, 696.5] { XCTAssertLessThan(minimumGray(x), 200, "visible dash \(x), \(transform)") }
            for x in stride(from: 460.0, through: 495, by: 0.5) { XCTAssertEqual(minimumGray(CGFloat(x)), 255, "erased middle \(x), \(transform)") }
            for x in stride(from: 705.0, through: 740, by: 0.5) { XCTAssertEqual(minimumGray(CGFloat(x)), 255, "erased tail \(x), \(transform)") }
        }
    }

    private final class Gate: @unchecked Sendable {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        func waitStarted() -> Bool { started.wait(timeout: .now() + 5) == .success }
    }
    private struct BlockedEngine: MemoryHandwritingEngine {
        let gate: Gate
        func recognize(_ snapshot: MemoryInkSnapshot) throws -> MemoryRecognition {
            XCTAssertFalse(Thread.isMainThread)
            gate.started.signal(); _ = gate.release.wait(timeout: .now() + 5)
            return .init(lines: [], words: [.init(original: "old")])
        }
    }
    private struct ImmediateEngine: MemoryHandwritingEngine {
        func recognize(_ snapshot: MemoryInkSnapshot) throws -> MemoryRecognition { .init(lines: [], words: [.init(original: "new")]) }
    }
    private struct ReadingEngine: MemoryHandwritingEngine {
        let words: [MemoryTextComparison.Word]
        func recognize(_ snapshot: MemoryInkSnapshot) throws -> MemoryRecognition {
            XCTAssertFalse(Thread.isMainThread)
            return .init(lines: [], words: words)
        }
    }
    @MainActor func testHandwrittenVerseNumberFilteringKeepsInternalBoundariesAndUncertainty() async throws {
        let snapshot = MemoryInkSnapshot(drawing: PKDrawing().dataRepresentation(), width: 1000, height: 1000)
        let inputs: [[MemoryTextComparison.Word]] = [MemoryTextComparison.words("1-2 lamp"),
                                                     MemoryTextComparison.words("1—2 lamp"),
                                                     MemoryTextComparison.words("12. lamp"),
                                                     [.init(original: "12", uncertain: true), .init(original: "lamp")],
                                                     [.init(original: "12", doubtful: true), .init(original: "lamp")]]
        for (index, words) in inputs.enumerated() {
            let controller = MemoryRecognitionController()
            controller.check(snapshot, engine: ReadingEngine(words: words), target: "lamp", verseNumbers: [12]) { (_: MemoryRecognition) in }
            for _ in 0..<100 where controller.busy { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(controller.busy)
            let reading = try XCTUnwrap(controller.result)
            let result = try XCTUnwrap(reading.comparison)
            if index == 2 {
                XCTAssertEqual(reading.words.map(\.original), ["lamp"])
                XCTAssertTrue(result.clean, "a certain presentation-punctuated verse number is ignored")
            } else {
                XCTAssertEqual(reading.words, words, "neither separated digits nor uncertain numbers can disappear")
                XCTAssertFalse(result.clean)
                XCTAssertNotEqual(result.suggestedGrade(revealed: false), "good")
                XCTAssertEqual(result.extras.count, 1)
            }
        }
    }
    @MainActor func testFullWordsWorkerRejectsEditedInputAndKeepsMainActorResponsive() async throws {
        let controller = MemoryRecognitionController()
        let target = Array(repeating: "a bronze lamp sits near a window", count: 25).joined(separator: " ")
        let words = MemoryTextComparison.words(Array(repeating: "bronze lamp window a", count: 256).joined(separator: " "))
        var accepted = false
        let start = ContinuousClock.now
        controller.checkWords(words, target: target) { _ in accepted = true }
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(100), "starting Check cannot perform the large comparison on this actor")
        XCTAssertTrue(controller.busy)
        controller.invalidate()
        for _ in 0..<500 where controller.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(accepted)
        XCTAssertNil(controller.result)
        controller.checkWords(MemoryTextComparison.words("red lamp"), target: "red lamp") { _ in accepted = true }
        for _ in 0..<100 where controller.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(accepted)
        XCTAssertTrue(controller.result!.comparison!.clean)
    }
    #if DEBUG
    func testDebugMixedRecognizerRequiresScratchAndRetainsInPlaceSlip() throws {
        XCTAssertNil(DebugMemoryHandwritingEngine.mixed(target: "a red lamp shines", scratchStore: nil))
        XCTAssertNil(DebugMemoryHandwritingEngine.mixed(target: "a red lamp shines", scratchStore: ""))
        for target in ["a red lamp shines", "a sample slip lamp"] {
            let engine = try XCTUnwrap(DebugMemoryHandwritingEngine.mixed(target: target, scratchStore: "/private/tmp/invented-qa"))
            let result = MemoryTextComparison.compare(target: target, reading: engine.words)
            XCTAssertEqual(result.target.map(\.status), [.matched, .wrong, .unclear, .matched])
            XCTAssertEqual(result.unclearGroups, [[2]])
        }
    }
    #endif
    @MainActor func testEditsEraseLeaveAndNewerJobRejectStaleWorker() async throws {
        let controller = MemoryRecognitionController()
        let snapshot = MemoryInkSnapshot(drawing: PKDrawing().dataRepresentation(), width: 1000, height: 1000)
        for action in ["write", "erase", "leave"] {
            let gate = Gate()
            var accepted = false
            controller.check(snapshot, engine: BlockedEngine(gate: gate)) { _ in accepted = true }
            let started = await Task.detached { gate.waitStarted() }.value
            XCTAssertTrue(started, action)
            XCTAssertTrue(controller.busy)
            let old = controller.generation
            controller.invalidate()
            XCTAssertFalse(controller.accepts(old))
            gate.release.signal()
            for _ in 0..<100 where controller.busy { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(controller.busy)
            XCTAssertNil(controller.result)
            XCTAssertFalse(accepted, action)
        }
        controller.check(snapshot, engine: ImmediateEngine()) { _ in }
        for _ in 0..<100 where controller.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(controller.result?.words.first?.original, "new")
    }
}
