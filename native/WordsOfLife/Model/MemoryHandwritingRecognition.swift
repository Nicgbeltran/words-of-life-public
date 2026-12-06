import CoreGraphics
import Foundation
import Observation
import PencilKit
import Vision
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct MemoryInkSnapshot: Codable, Sendable {
    let drawing: Data
    let width: Double
    let height: Double

    /// The page as Check or Save took it, for a worker to serialize. A PKDrawing is a value, so
    /// taking it costs nothing, while `dataRepresentation()` grows with every stroke (about 2 µs a
    /// stroke on an M5 Mac) and ran on the main actor each time Check or Save was tapped.
    struct Pending: Sendable {
        let drawing: PKDrawing
        let width: Double
        let height: Double
        func serialized() -> MemoryInkSnapshot { .init(drawing: drawing.dataRepresentation(), width: width, height: height) }
    }
}

struct MemoryRecognition: Sendable {
    struct Candidate: Codable, Equatable, Sendable { let text: String; let confidence: Float }
    struct Line: Codable, Sendable {
        let candidates: [Candidate]
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }
    let lines: [Line]
    let words: [MemoryTextComparison.Word]
    let verificationLines: [Line]
    let comparison: MemoryTextComparison.Result?
    init(lines: [Line], words: [MemoryTextComparison.Word], verificationLines: [Line] = [], comparison: MemoryTextComparison.Result? = nil) {
        self.lines = lines; self.words = words; self.verificationLines = verificationLines; self.comparison = comparison
    }

    /// One construction path for the engine and acceptance harness. Neither the expected
    /// passage nor an expected-word vocabulary participates in recognition evidence.
    static func pageWords(from lines: [[Candidate]], verification: [[Candidate]]? = nil) -> [MemoryTextComparison.Word] {
        let primary = lines.flatMap { words(from: $0) }
        guard let verification else { return primary }
        return checking(primary, against: verification.flatMap { words(from: $0) })
    }

    /// Alternatives are usually spelling noise, not a reason to turn a correct word orange.
    /// Keep the top reading; only poor primary confidence and meaning-changing evidence
    /// prevent an exact match. Keep candidate groups so mismatches and extras are unclear
    /// only when an alternative could change their verdict against the passage.
    static func words(from candidates: [Candidate], minimumConfidence: Float = 0.9,
                      poorConfidence: Float = 0.5) -> [MemoryTextComparison.Word] {
        guard let best = candidates.first else { return [] }
        var words = MemoryTextComparison.words(best.text)
        for index in words.indices {
            words[index].uncertain = best.confidence < poorConfidence
            words[index].doubtful = best.confidence < minimumConfidence
        }
        for candidate in candidates.dropFirst() {
            words = checking(words, against: MemoryTextComparison.words(candidate.text))
        }
        return words
    }

    // Deliberately bounded English compounds with legitimate separated readings.
    // OCR joins such as "lampburning" are not meaningful boundary alternatives.
    private static let meaningfulJoins: Set<String> = [
        "notable", "nowhere", "cannot", "nobody", "nothing", "maybe", "apart", "awhile",
        "everyday", "everyone", "anyone", "someone", "anybody", "somebody",
        "everything", "anything", "something", "sometime", "anytime", "anymore", "another"
    ]
    private static let negatives: Set<String> = [
        "not", "no", "nor", "never", "none", "nothing", "neither", "nobody", "nowhere", "cannot",
        // Raw handwriting recognition can lose the apostrophe in a negative contraction.
        "cant", "dont", "doesnt", "didnt", "isnt", "arent", "wasnt", "werent", "wont",
        "wouldnt", "shouldnt", "couldnt", "havent", "hasnt", "hadnt", "mustnt", "neednt", "aint"
    ]
    private static func negations(_ words: [MemoryTextComparison.Word]) -> [String] {
        words.flatMap { $0.boundaryForm.split(separator: " ").map(String.init) }
            .filter { negatives.contains($0) || $0.hasSuffix("n't") }
    }
    private static func changesMeaning(_ first: [MemoryTextComparison.Word], _ second: [MemoryTextComparison.Word]) -> Bool {
        if negations(first) != negations(second) { return true }
        let letters = first.map(\.normalized).joined()
        guard !letters.isEmpty, letters == second.map(\.normalized).joined(),
              first.map(\.boundaryForm).joined(separator: " ") != second.map(\.boundaryForm).joined(separator: " ") else { return false }
        return meaningfulJoins.contains(letters) || letters.contains(where: \.isNumber)
    }

    static func checking(_ primary: [MemoryTextComparison.Word], against other: [MemoryTextComparison.Word]) -> [MemoryTextComparison.Word] {
        guard !primary.isEmpty else { return primary }
        let comparison = MemoryTextComparison.compare(target: primary.map(\.original).joined(separator: " "), reading: other, aligningReadings: true)
        let groups = Dictionary(grouping: comparison.target, by: \.inputIndices)
        var words = primary
        func record(_ range: Range<Int>, replacement: [String], canChangePresence: Bool = true) {
            let originals = range.map { primary[$0].boundaryForm }
            guard !range.isEmpty, originals != replacement else { return }
            for index in range {
                let evidence = MemoryTextComparison.Alternative(offset: range.lowerBound - index,
                    originals: originals, replacement: replacement, canChangePresence: canChangePresence)
                if !words[index].alternatives.contains(evidence) { words[index].alternatives.append(evidence) }
            }
        }
        for word in comparison.target {
            let group = word.inputIndices.isEmpty ? [word] : groups[word.inputIndices]!
            let original = group.map { primary[$0.index] }
            let alternative = word.inputIndices.map { other[$0] }
            record(group.first!.index..<(group.last!.index + 1), replacement: alternative.map(\.boundaryForm), canChangePresence: false)
            let boundaryDiffers = original.map(\.boundaryForm).joined(separator: " ") != alternative.map(\.boundaryForm).joined(separator: " ")
            if word.status != .matched || alternative.contains(where: \.hasRecognitionDoubt) {
                words[word.index].doubtful = true
            }
            if group.count != alternative.count ||
                (boundaryDiffers && original.map(\.normalized).joined() == alternative.map(\.normalized).joined()) ||
                alternative.contains(where: \.presenceDoubtful) {
                words[word.index].presenceDoubtful = true
            }
            if changesMeaning(original, alternative) || alternative.contains(where: \.meaningDoubtful) {
                words[word.index].meaningDoubtful = true
            }
        }
        for extra in comparison.extras {
            let before = comparison.target.last { $0.inputIndices.last.map { $0 < extra.index } ?? false }
            let after = comparison.target.first { $0.inputIndices.first.map { $0 > extra.index } ?? false }
            let neighbors = [before?.index, after?.index].compactMap { $0 }
            for at in neighbors {
                words[at].doubtful = true
                words[at].presenceDoubtful = true
                if !negations([extra.word]).isEmpty || extra.word.meaningDoubtful { words[at].meaningDoubtful = true }
            }
        }
        // Keep each differing run together between identical one-to-one anchors.
        // Otherwise a noisy join can look like a deletion plus a substitution,
        // falsely making one of two words optional although every reading is extra.
        var previous = (primary: -1, other: -1)
        var anchors: [(primary: Int, other: Int)] = comparison.target.compactMap { word in
            guard word.inputIndices.count == 1, groups[word.inputIndices]?.count == 1,
                  primary[word.index].boundaryForm == other[word.inputIndices[0]].boundaryForm else { return nil }
            return (word.index, word.inputIndices[0])
        }
        anchors.append((primary.count, other.count))
        for anchor in anchors {
            let source = (previous.primary + 1)..<anchor.primary
            let alternate = (previous.other + 1)..<anchor.other
            if !source.isEmpty {
                record(source, replacement: other[alternate].map(\.boundaryForm))
            } else if !alternate.isEmpty {
                // An insertion has no primary word of its own; retain its neighbors
                // as context, including the inserted reading's exact placement.
                let lower = max(0, previous.primary), upper = min(primary.count, anchor.primary + 1)
                let otherLower = max(0, previous.other), otherUpper = min(other.count, anchor.other + 1)
                record(lower..<upper, replacement: other[otherLower..<otherUpper].map(\.boundaryForm))
            }
            previous = anchor
        }

        // Lift evidence found only in a raw candidate into the corrected top's
        // coordinates. Preserve the whole replacement group, never a bag of words.
        struct Evidence: Hashable {
            let start: Int; let originals: [String]; let replacement: [String]; let canChangePresence: Bool
        }
        var nested: Set<Evidence> = []
        let otherForms = other.map(\.boundaryForm)
        for (index, word) in other.enumerated() {
            for alternative in word.alternatives {
                let start = index + alternative.offset, end = start + alternative.originals.count
                guard start >= 0, start < end, end <= other.count,
                      Array(otherForms[start..<end]) == alternative.originals else { continue }
                nested.insert(Evidence(start: start, originals: alternative.originals, replacement: alternative.replacement,
                                       canChangePresence: alternative.canChangePresence))
            }
        }
        for evidence in nested {
            let end = evidence.start + evidence.originals.count
            var affected = comparison.target.filter { $0.inputIndices.contains { evidence.start <= $0 && $0 < end } }
            if affected.isEmpty {
                affected = [comparison.target.last { $0.inputIndices.last.map { $0 < evidence.start } ?? false },
                            comparison.target.first { $0.inputIndices.first.map { $0 >= end } ?? false }].compactMap { $0 }
            }
            guard let first = affected.first?.index, let last = affected.last?.index else { continue }
            let mapped = comparison.target[first...last].flatMap(\.inputIndices)
            let lower = min(mapped.min() ?? evidence.start, evidence.start)
            let upper = max(mapped.max().map { $0 + 1 } ?? end, end)
            record(first..<(last + 1), replacement: Array(otherForms[lower..<evidence.start]) + evidence.replacement + Array(otherForms[end..<upper]),
                   canChangePresence: evidence.canChangePresence)
        }
        for index in words.indices where words[index].presenceDoubtful {
            var before = index - 1, after = index + 1
            while before >= 0 && words[before].boundaryForm == words[index].boundaryForm {
                words[before].presenceDoubtful = true
                if words[index].alternatives.contains(where: { $0.canChangePresence && $0.originals == [words[index].boundaryForm] && $0.replacement.isEmpty }) {
                    record(before..<(before + 1), replacement: [])
                }
                before -= 1
            }
            while after < words.count && words[after].boundaryForm == words[index].boundaryForm {
                words[after].presenceDoubtful = true
                if words[index].alternatives.contains(where: { $0.canChangePresence && $0.originals == [words[index].boundaryForm] && $0.replacement.isEmpty }) {
                    record(after..<(after + 1), replacement: [])
                }
                after += 1
            }
        }
        return words
    }

}

/// Takes original strokes, so a future OS 27 PKStrokeRecognizer adapter fits without changing UI.
/// Implementations are synchronous worker work; no UIKit canvas or study model crosses the boundary.
protocol MemoryHandwritingEngine: Sendable {
    func recognize(_ snapshot: MemoryInkSnapshot) throws -> MemoryRecognition
}

struct VisionMemoryHandwritingEngine: MemoryHandwritingEngine {
    struct Configuration: Codable, Sendable {
        var name = "accurate-verified"
        var accurate = true
        var languageCorrection = true
        var customWords: [String] = []
        var verifyWithoutCorrection = true
        static func benchmark(words: [String]) -> [Configuration] {
            [Configuration(name: "accurate-unbiased", languageCorrection: false, verifyWithoutCorrection: false),
             Configuration(name: "accurate-correction", verifyWithoutCorrection: false), Configuration(),
             Configuration(name: "accurate-custom", customWords: words, verifyWithoutCorrection: false),
             Configuration(name: "fast-unbiased", accurate: false, languageCorrection: false, verifyWithoutCorrection: false)]
        }
    }

    var configuration = Configuration()

    func recognize(_ snapshot: MemoryInkSnapshot) throws -> MemoryRecognition {
        precondition(!Thread.isMainThread, "Memory recognition must run on a worker")
        guard snapshot.width.isFinite, snapshot.height.isFinite,
              snapshot.width >= 1, snapshot.width <= 6000, snapshot.height >= 1, snapshot.height <= 6000 else {
            throw RecognitionProblem.invalidSize
        }
        let drawing = try PKDrawing(data: snapshot.drawing)
        let pen = drawing.strokes.filter { $0.ink.inkType != .marker && !$0.path.isEmpty }
        guard let ink = pen.map(\.renderBounds).reduce(nil as CGRect?, { $0?.union($1) ?? $1 }) else {
            return MemoryRecognition(lines: [], words: [])
        }
        let page = CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height)
        let bands = MemoryInkRenderer.bands(for: ink, page: page)
        var lines: [MemoryRecognition.Line] = [], verificationLines: [MemoryRecognition.Line] = []
        for (index, band) in bands.enumerated() {
            try Task.checkCancellation()
            guard let image = MemoryInkRenderer.render(pen, band: band) else { throw RecognitionProblem.render }
            let top = index == 0 ? band.minY : (bands[index - 1].maxY + band.minY) / 2
            let bottom = index == bands.count - 1 ? band.maxY : (band.maxY + bands[index + 1].minY) / 2
            func read(correction: Bool, customWords: [String]) throws -> [MemoryRecognition.Line] {
                try Task.checkCancellation()
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = configuration.accurate ? .accurate : .fast
                request.recognitionLanguages = ["en-US"]
                request.usesLanguageCorrection = correction
                request.customWords = customWords
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                return (request.results ?? []).compactMap { observation in
                    let bb = observation.boundingBox
                    let box = CGRect(x: band.minX + bb.minX * band.width, y: band.minY + (1 - bb.maxY) * band.height,
                                     width: bb.width * band.width, height: bb.height * band.height)
                    guard box.midY >= top, box.midY < bottom else { return nil }
                    let candidates = observation.topCandidates(3).map { MemoryRecognition.Candidate(text: $0.string, confidence: $0.confidence) }
                    return .init(candidates: candidates, x: box.minX, y: box.minY, width: box.width, height: box.height)
                }
            }
            lines += try read(correction: configuration.languageCorrection, customWords: configuration.customWords)
            if configuration.verifyWithoutCorrection {
                verificationLines += try read(correction: false, customWords: [])
            }
        }
        lines = Self.ordered(lines)
        verificationLines = Self.ordered(verificationLines)
        let words = MemoryRecognition.pageWords(from: lines.map(\.candidates),
                                                 verification: configuration.verifyWithoutCorrection ? verificationLines.map(\.candidates) : nil)
        return MemoryRecognition(lines: lines, words: words.isEmpty ? [.init(original: "Unreadable ink", uncertain: true)] : words,
                                 verificationLines: verificationLines)
    }
    private static func ordered(_ lines: [MemoryRecognition.Line]) -> [MemoryRecognition.Line] {
        // Form rows first, then order within each row; avoid a non-transitive tolerant comparator.
        let byY = lines.sorted { (a: MemoryRecognition.Line, b: MemoryRecognition.Line) in
            if a.y != b.y { return a.y < b.y }; return a.x < b.x
        }
        var rows: [[MemoryRecognition.Line]] = []
        for line in byY {
            if let first = rows.last?.first, abs(line.y - first.y) <= min(line.height, first.height) / 2 {
                rows[rows.count - 1].append(line)
            } else { rows.append([line]) }
        }
        return rows.flatMap { $0.sorted { $0.x < $1.x } }
    }
    enum RecognitionProblem: LocalizedError {
        case invalidSize, render
        var errorDescription: String? { "This page couldn't be read. Try again or use Full words." }
    }
}

/// Practice-specific ink-only rendering. Preserves PencilKit eraser masks and stroke transforms.
/// No answer, rules or UI screenshot is an input. Each grayscale band is at most 2200² pixels.
enum MemoryInkRenderer {
    static func bands(for ink: CGRect, page: CGRect) -> [CGRect] {
        let area = ink.insetBy(dx: -24, dy: -24).intersection(page)
        guard !area.isNull, area.width > 0, area.height > 0 else { return [] }
        let height = max(200, area.width * 1.1)
        var y = area.minY, bands: [CGRect] = []
        while y < area.maxY {
            let h = min(height, area.maxY - y)
            bands.append(CGRect(x: area.minX, y: y, width: area.width, height: h))
            if y + h >= area.maxY { break }
            y += height * 0.88
        }
        return bands
    }
    static func render(_ strokes: [PKStroke], band: CGRect) -> CGImage? {
        let scale = min(3, 2200 / max(band.width, band.height))
        let width = Int((band.width * scale).rounded(.up)), height = Int((band.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 2200, height <= 2200,
              let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        cg.setFillColor(gray: 1, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        cg.translateBy(x: 0, y: CGFloat(height)); cg.scaleBy(x: scale, y: -scale)
        cg.translateBy(x: -band.minX, y: -band.minY)
        cg.setFillColor(gray: 0, alpha: 1); cg.setStrokeColor(gray: 0, alpha: 1); cg.setLineCap(.round)
        for stroke in strokes where stroke.renderBounds.intersects(band) {
            cg.saveGState(); cg.concatenate(stroke.transform)
            // Masks are in the original stroke's coordinate system. Clip there, then
            // move both path and mask with the context. Ranges alone resurrect twice-erased ink.
            if let mask = stroke.mask {
                cg.addPath(mask.cgPath)
                #if os(iOS)
                cg.clip(using: mask.usesEvenOddFillRule ? .evenOdd : .winding)
                #else
                cg.clip(using: mask.windingRule == .evenOdd ? .evenOdd : .winding)
                #endif
            }
            // Made anew without its transform: from iOS 27 PencilKit keeps the ranges it read when
            // the path or mask was set, against the transform then (PencilStyles.unmoved).
            let original = PKStroke(ink: stroke.ink, path: stroke.path, transform: .identity, mask: stroke.mask, randomSeed: stroke.randomSeed)
            for range in original.maskedPathRanges {
                var previous: PKStrokePoint?
                for point in stroke.path.interpolatedPoints(in: range, by: .distance(2)) {
                    let lineWidth = max(1, point.size.width)
                    if let previous {
                        cg.setLineWidth(lineWidth)
                        cg.move(to: previous.location); cg.addLine(to: point.location); cg.strokePath()
                    } else {
                        cg.fillEllipse(in: CGRect(x: point.location.x - lineWidth / 2, y: point.location.y - lineWidth / 2,
                                                 width: lineWidth, height: lineWidth))
                    }
                    previous = point
                }
            }
            cg.restoreGState()
        }
        return cg.makeImage()
    }
}

/// One job per canvas. Edits/erase/navigation invalidate acceptance without queuing new workers.
@MainActor @Observable
final class MemoryRecognitionController {
    private(set) var generation = 0
    private(set) var busy = false
    private(set) var result: MemoryRecognition?
    private(set) var problem: String?
    private var task: Task<Void, Never>?

    @discardableResult func invalidate() -> Int {
        generation += 1; result = nil; problem = nil
        task?.cancel()
        return generation
    }
    func accepts(_ token: Int) -> Bool { token == generation }
    func checkWords(_ words: [MemoryTextComparison.Word], target: String,
                    completed: @escaping (MemoryRecognition) -> Void) {
        start(work: {
            precondition(!Thread.isMainThread, "Memory comparison must run on a worker")
            return MemoryRecognition(lines: [], words: words, comparison: MemoryTextComparison.compare(target: target, reading: words))
        }, completed: completed)
    }
    func check(_ snapshot: MemoryInkSnapshot, engine: any MemoryHandwritingEngine,
               target: String? = nil, verseNumbers: Set<Int> = [],
               completed: @escaping (MemoryRecognition) -> Void) {
        check(taking: { snapshot }, engine: engine, target: target, verseNumbers: verseNumbers, completed: completed)
    }
    /// The page as Check took it, serialized on the worker with the reading.
    func check(_ page: MemoryInkSnapshot.Pending, engine: any MemoryHandwritingEngine,
               target: String? = nil, verseNumbers: Set<Int> = [],
               completed: @escaping (MemoryRecognition) -> Void) {
        check(taking: { page.serialized() }, engine: engine, target: target, verseNumbers: verseNumbers, completed: completed)
    }
    private func check(taking snapshot: @escaping @Sendable () -> MemoryInkSnapshot, engine: any MemoryHandwritingEngine,
                       target: String?, verseNumbers: Set<Int>, completed: @escaping (MemoryRecognition) -> Void) {
        start(work: {
            let reading = try engine.recognize(snapshot())
            try Task.checkCancellation()
            guard let target else { return reading }
            let words = reading.words.filter { (word: MemoryTextComparison.Word) in
                guard let number = word.writtenVerseNumber else { return true }
                return word.hasRecognitionDoubt || !verseNumbers.contains(number)
            }
            return MemoryRecognition(lines: reading.lines, words: words, verificationLines: reading.verificationLines,
                                     comparison: MemoryTextComparison.compare(target: target, reading: words))
        }, completed: completed)
    }
    private func start(work: @escaping @Sendable () throws -> MemoryRecognition,
                       completed: @escaping (MemoryRecognition) -> Void) {
        guard !busy else { return }
        let token = invalidate()
        busy = true
        task = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated, operation: work)
            let outcome = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard let self else { return }
            self.busy = false
            guard self.accepts(token), !Task.isCancelled else { return }
            switch outcome {
            case .success(let result): self.result = result; completed(result)
            case .failure(let error): self.problem = error.localizedDescription
            }
        }
    }
}

#if DEBUG
/// Enabled only in a scratch-store launch. Real strokes still go through the mounted canvas.
struct DebugMemoryHandwritingEngine: MemoryHandwritingEngine {
    let words: [MemoryTextComparison.Word]
    static func mixed(target: String, scratchStore: String?) -> Self? {
        guard let scratchStore, !scratchStore.isEmpty else { return nil }
        var words = MemoryTextComparison.words(target)
        if words.count >= 3 {
            words[1] = .init(original: "sample-slip", boundariesConfirmed: true)
            words[2] = .init(original: "sample-reading", uncertain: true)
        }
        return Self(words: words)
    }
    func recognize(_ snapshot: MemoryInkSnapshot) throws -> MemoryRecognition {
        MemoryRecognition(lines: [], words: words)
    }
}
#endif
