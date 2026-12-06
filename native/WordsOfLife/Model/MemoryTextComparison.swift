import Foundation

enum MemoryInputMode: String, CaseIterable {
    case firstLetters, fullWords, handwriting
    var label: String {
        switch self { case .firstLetters: "First letters"; case .fullWords: "Full words"; case .handwriting: "Handwriting" }
    }
}

/// Exact words, never semantic similarity. Originals survive normalization for NASB95 feedback.
enum MemoryTextComparison {
    enum Status: String, Codable, Sendable { case matched, wrong, missing, unclear }
    /// A candidate's replacement for a contiguous group, relative to the owning word.
    /// Boundary forms keep both the letters and the candidate's grouping. Originals
    /// validate the range after a human correction changes words or token count.
    struct Alternative: Equatable, Hashable, Codable, Sendable {
        let offset: Int
        let originals: [String]
        let replacement: [String]
        // Individual aligned pairs retain spelling evidence after a neighboring Fix.
        // Only complete candidate runs can establish removal/absorption of extras.
        var canChangePresence = true
    }
    struct Word: Equatable, Codable, Sendable {
        var original: String
        /// The reading may be wrong whatever it says: it stays unclear even when it matches.
        var uncertain: Bool = false
        /// Ordinary OCR spelling noise; the recorded alternatives decide whether a slip is unclear.
        var doubtful = false
        /// A disagreement changes negation or a known meaningful word boundary.
        var meaningDoubtful = false
        /// Another reading omits this token or absorbs it into a neighbour.
        var presenceDoubtful = false
        var alternatives: [Alternative] = []
        /// Recognition evidence only. Extra.requiresConfirmation resolves it against the passage.
        var requiresConfirmation: Bool { uncertain || presenceDoubtful }
        var hasRecognitionDoubt: Bool { uncertain || doubtful || meaningDoubtful || presenceDoubtful }
        var boundariesConfirmed = false
        var spacingConfirmed = false
        var normalized: String { MemoryTextComparison.normalize(original) }
        var boundaryForm: String { MemoryTextComparison.normalizedForm(original, keepingInternalBoundaries: true) }
        var writtenVerseNumber: Int? {
            let folded = normalized
            guard boundaryForm == folded else { return nil }
            return Int(folded)
        }
    }
    struct TargetWord: Equatable, Codable, Sendable, Identifiable {
        let index: Int
        let original: String
        let status: Status
        let reading: String
        let inputIndices: [Int]
        var id: Int { index }
    }
    struct Extra: Equatable, Codable, Sendable, Identifiable {
        let index: Int
        let word: Word
        var alternativeChangesVerdict = false
        var requiresConfirmation: Bool { word.uncertain || alternativeChangesVerdict }
        var id: Int { index }
    }
    struct Result: Equatable, Codable, Sendable {
        let target: [TargetWord]
        let extras: [Extra]
        var unclear: Int { target.filter { $0.status == .unclear }.count + extras.filter { $0.requiresConfirmation }.count }
        var slips: Int { target.filter { $0.status == .wrong || $0.status == .missing }.count + extras.filter { !$0.requiresConfirmation }.count }
        var matched: Int { target.filter { $0.status == .matched }.count }
        var unclearGroups: [[Int]] {
            var groups = target.filter { $0.status == .unclear }.map(\.inputIndices)
            groups += extras.filter { $0.requiresConfirmation }.map { [$0.index] }
            return groups.reduce(into: []) { (result: inout [[Int]], indices: [Int]) in
                if !indices.isEmpty && !result.contains(indices) { result.append(indices) }
            }
        }
        var spacingGroups: [[Int]] {
            unclearGroups.filter { indices in
                let group = target.filter { $0.inputIndices == indices }
                let expected = group.map { MemoryTextComparison.normalize($0.original) }.joined()
                let read = group.first.map { MemoryTextComparison.normalize($0.reading) } ?? ""
                let expectedBoundaries = group.map { MemoryTextComparison.normalizedForm($0.original, keepingInternalBoundaries: true) }.joined(separator: " ")
                let readBoundaries = group.first.map { MemoryTextComparison.normalizedForm($0.reading, keepingInternalBoundaries: true) } ?? ""
                return !expected.isEmpty && expected == read && expectedBoundaries != readBoundaries
            }
        }
        var missing: Int { target.filter { $0.status == .missing }.count }
        var clean: Bool { !target.isEmpty && slips == 0 && unclear == 0 }
        func suggestedGrade(revealed: Bool) -> String? {
            guard unclear == 0, !target.isEmpty else { return nil }
            if revealed { return "again" }
            if slips == 0 { return "good" }
            return slips <= max(1, Int((Double(target.count) * 0.1).rounded())) ? "hard" : "again"
        }
    }

    static func normalize(_ text: String) -> String {
        normalizedForm(text, keepingInternalBoundaries: false)
    }

    fileprivate static func normalizedForm(_ text: String, keepingInternalBoundaries: Bool) -> String {
        // Keep an interior apostrophe: “we’re” is not “were”. Outside quotes are presentation.
        let characters = Array(text.lowercased().map { ["’", "‘", "ʼ"].contains($0) ? Character("'") : $0 })
        var result = ""
        var boundaryPending = false
        for (index, character) in characters.enumerated() {
            let interiorApostrophe = character == "'" && index > 0 && index + 1 < characters.count &&
                characters[index - 1].isLetter && characters[index + 1].isLetter
            if character.isLetter || character.isNumber || interiorApostrophe {
                if keepingInternalBoundaries && boundaryPending && !result.isEmpty { result.append(" ") }
                result.append(character)
                boundaryPending = false
            } else {
                // Deleting an internal dash/mark cannot silently join two different words.
                // Leading/trailing presentation punctuation does not introduce a boundary.
                boundaryPending = true
            }
        }
        return result
    }

    static func words(_ text: String, verseNumbers: Set<Int> = []) -> [Word] {
        // Preserve punctuation on each whitespace-delimited original; punctuation-only pieces vanish.
        text.split(whereSeparator: \.isWhitespace).compactMap { piece -> Word? in
            let original = String(piece)
            let folded = normalize(original)
            guard !folded.isEmpty else { return nil }
            let word = Word(original: original)
            if let number = word.writtenVerseNumber, verseNumbers.contains(number) { return nil }
            return word
        }
    }

    static func compare(target: String, answer: String, verseNumbers: Set<Int> = []) -> Result {
        compare(target: target, reading: words(answer, verseNumbers: verseNumbers))
    }

    private struct Step { let target: Int; let input: Int; let exact: Bool }

    /// Similarity affects alignment only; it never makes a different word correct.
    static func similar(_ a: String, _ b: String) -> Bool {
        similar(Array(a), Array(b))
    }
    private static func similar(_ a: [Character], _ b: [Character]) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let limit = max(1, (max(a.count, b.count) + 1) / 3)
        guard abs(a.count - b.count) <= limit else { return false }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var next = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                next[j] = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            row = next
        }
        return row[b.count] <= limit
    }

    /// OCR alternatives use global unit-cost alignment: a different last word is a
    /// substitution, not an unfinished recall followed by an unrelated extra.
    static func compare(target text: String, reading: [Word], aligningReadings: Bool = false) -> Result {
        let target = words(text)
        // Five verses are small. Cap hostile pasted input without silently accepting its tail.
        let input = Array(reading.prefix(1024))
        let n = target.count, m = input.count
        let columns = m + 1
        // Integer twentieths keep ties exact. Negative match rewards are safe: every edge
        // advances i or j, so this is a DAG, not a cyclic shortest-path algorithm.
        var costs = Array(repeating: Int.max, count: (n + 1) * columns)
        var steps = Array<Step?>(repeating: nil, count: costs.count)
        costs[0] = 0
        func offset(_ i: Int, _ j: Int) -> Int { i * columns + j }
        let targetForms = target.map(\.normalized), inputForms = input.map(\.normalized)
        let targetBoundaries = target.map(\.boundaryForm), inputBoundaries = input.map(\.boundaryForm)
        let characters = Dictionary(uniqueKeysWithValues: Set(targetForms + inputForms).map { ($0, Array($0)) })
        struct Pair: Hashable { let target: String; let input: String }
        var similarities: [Pair: Bool] = [:]
        // Repeated words share one character-distance calculation. No Levenshtein work
        // or normalization in the DP transitions, including the neighboring-run reward.
        var pairs = Array(repeating: UInt8(0), count: n * m)
        for i in 0..<n {
            for j in 0..<m {
                let exact = targetForms[i] == inputForms[j] &&
                    (!input[j].boundariesConfirmed || targetBoundaries[i] == inputBoundaries[j])
                if exact { pairs[i * m + j] = 2; continue }
                if aligningReadings { continue }
                let key = Pair(target: targetForms[i], input: inputForms[j])
                let near: Bool
                if let cached = similarities[key] { near = cached }
                else {
                    near = similar(characters[key.target]!, characters[key.input]!)
                    similarities[key] = near
                }
                pairs[i * m + j] = near ? 1 : 0
            }
        }
        func near(_ i: Int, _ j: Int) -> Bool {
            i >= 0 && j >= 0 && i < n && j < m && pairs[i * m + j] > 0
        }
        func joins(_ forms: [String], count: Int) -> [String] {
            forms.indices.map { at in at + count <= forms.count ? forms[at..<at + count].joined() : "" }
        }
        let targetJoins = [2: joins(targetForms, count: 2), 3: joins(targetForms, count: 3)]
        let inputJoins = [2: joins(inputForms, count: 2), 3: joins(inputForms, count: 3)]
        let content = targetForms.map { $0.count >= 4 }
        for i in 0...n {
            for j in 0...m {
                let base = costs[offset(i, j)]
                guard base != Int.max else { continue }
                func offer(_ a: Int, _ b: Int, _ price: Int, exact: Bool) {
                    let at = offset(i + a, j + b)
                    let previous = steps[at]
                    // Equal-cost replacements stay in place; exact/spacing pairs win
                    // over substitutions, which win over separate missing/extra steps.
                    let rank = exact ? 2 : (a > 0 && b > 0 ? 1 : 0)
                    let previousRank = previous.map { $0.exact ? 2 : ($0.target > 0 && $0.input > 0 ? 1 : 0) } ?? -1
                    if base + price < costs[at] || (base + price == costs[at] && rank > previousRank) {
                        costs[at] = base + price
                        steps[at] = Step(target: a, input: b, exact: exact)
                    }
                }
                if i < n && j < m {
                    if pairs[i * m + j] == 2 {
                        // A matched content word, or a match beside another, anchors the
                        // reading more than a lone "to" or "you" elsewhere in the verse.
                        let run = near(i - 1, j - 1) || near(i + 1, j + 1) ? 6 : 0
                        offer(1, 1, aligningReadings ? 0 : -((content[i] ? 6 : 0) + run), exact: true)
                    } else {
                        offer(1, 1, aligningReadings || pairs[i * m + j] == 1 ? 20 : 40, exact: false)
                    }
                    // Exact split/join alternatives only, never fuzzy word acceptance.
                    for count in 2...3 {
                        if j + count <= m && !input[j..<j + count].contains(where: { $0.boundariesConfirmed }) && targetForms[i] == inputJoins[count]![j] {
                            offer(1, count, 1, exact: true)
                        }
                        if i + count <= n && !input[j].boundariesConfirmed && targetJoins[count]![i] == inputForms[j] {
                            offer(count, 1, 1, exact: true)
                        }
                    }
                }
                // Words after the last written one are where the attempt stopped, so skipping
                // half the verse to reach a far "you" costs more than leaving the end unwritten.
                if i < n { offer(1, 0, !aligningReadings && j == m ? 10 : 20, exact: false) }
                if j < m { offer(0, 1, 20, exact: false) }
            }
        }
        var i = n, j = m
        var aligned: [TargetWord] = [], extras: [Extra] = []
        while i > 0 || j > 0 {
            guard let step = steps[offset(i, j)] else { break }
            let indices = Array((j - step.input)..<j)
            let read = indices.map { input[$0].original }.joined(separator: " ")
            let uncertain = indices.contains { input[$0].uncertain || (step.exact && input[$0].meaningDoubtful) }
            let internalBoundaryDiffers = step.target == 1 && step.input == 1 &&
                target[i - 1].boundaryForm != input[j - 1].boundaryForm
            let ambiguousSpacing = step.exact && (step.target > 1 || step.input > 1 || internalBoundaryDiffers) &&
                !indices.allSatisfy { input[$0].spacingConfirmed }
            if step.target == 0 {
                extras.append(Extra(index: j - 1, word: input[j - 1]))
            } else {
                let status: Status = step.input == 0 ? .missing : (uncertain || ambiguousSpacing) ? .unclear :
                    step.exact ? .matched : .wrong
                for index in (i - step.target)..<i {
                    aligned.append(TargetWord(index: index, original: target[index].original, status: status,
                                              reading: read, inputIndices: indices))
                }
            }
            i -= step.target; j -= step.input
        }
        extras += reading.dropFirst(1024).enumerated().map { Extra(index: $0.offset + 1024, word: $0.element) }
        let result = Result(target: aligned.sorted { $0.index < $1.index }, extras: extras.sorted { $0.index < $1.index })
        // OCR-to-OCR alignment builds evidence, so it must not recursively evaluate it.
        return aligningReadings ? result : resolvingAlternatives(result, input: input)
    }

    private static func resolvingAlternatives(_ result: Result, input: [Word]) -> Result {
        struct Group: Hashable {
            let start: Int; let originals: [String]; let replacement: [String]; let canChangePresence: Bool
        }
        var groups: Set<Group> = []
        let forms = input.map(\.boundaryForm)
        for (index, word) in input.enumerated() {
            for alternative in word.alternatives {
                let start = index + alternative.offset, end = start + alternative.originals.count
                guard start >= 0, start < end, end <= input.count,
                      Array(forms[start..<end]) == alternative.originals,
                      !input[start..<end].contains(where: \.boundariesConfirmed) else { continue }
                groups.insert(Group(start: start, originals: alternative.originals, replacement: alternative.replacement,
                                    canChangePresence: alternative.canChangePresence))
            }
        }
        var unclearTargets: Set<Int> = [], unclearExtras: Set<Int> = []
        for group in groups {
            var lower = group.start, upper = lower + group.originals.count
            let touched = result.target.filter { $0.inputIndices.contains { lower <= $0 && $0 < upper } }
            // A top split/join may straddle the evidence range. Preserve that context.
            if let first = touched.flatMap(\.inputIndices).min(), let last = touched.flatMap(\.inputIndices).max() {
                lower = min(lower, first); upper = max(upper, last + 1)
            }
            let replacement = Array(forms[lower..<group.start]) + group.replacement +
                Array(forms[(group.start + group.originals.count)..<upper])
            // Candidate boundary forms can contain internal spaces. Keep each original
            // token intact so the same split/join guard applies to alternative readings.
            let other = replacement.map { Word(original: $0) }
            let before = result.target.last { $0.inputIndices.last.map { $0 < lower } ?? false }?.index ?? -1
            let after = result.target.first { $0.inputIndices.first.map { $0 >= upper } ?? false }?.index ?? result.target.count
            // Missing words between the neighboring anchors belong to this spot too.
            let local = Array(result.target[(before + 1)..<after])
            let checked = compare(target: local.map(\.original).joined(separator: " "), reading: other, aligningReadings: true)
            for word in checked.target {
                let original = local[word.index]
                let spacingPair = word.status == .unclear && !word.inputIndices.isEmpty &&
                    normalize(word.reading) == checked.target.filter { $0.inputIndices == word.inputIndices }.map { normalize($0.original) }.joined()
                if (word.status == .matched || spacingPair) && original.status == .wrong {
                    unclearTargets.insert(original.index)
                }
            }
            // A respacing that remains extra is still a slip. Removal or absorption
            // is relevant only when the alternative leaves no extra/mismatched token.
            if group.canChangePresence && checked.extras.isEmpty && !checked.target.contains(where: { $0.status == .wrong }) {
                for extra in result.extras where lower <= extra.index && extra.index < upper {
                    unclearExtras.insert(extra.index)
                }
            }
        }
        return Result(target: result.target.map { word in
            guard unclearTargets.contains(word.index) else { return word }
            return TargetWord(index: word.index, original: word.original, status: .unclear,
                              reading: word.reading, inputIndices: word.inputIndices)
        }, extras: result.extras.map { extra in
            var extra = extra; extra.alternativeChangesVerdict = unclearExtras.contains(extra.index); return extra
        })
    }
}

/// A retry or mode switch cannot turn a helped recall into a clean first attempt.
struct MemoryWritingAttempt {
    let target: String
    private(set) var firstReading: [MemoryTextComparison.Word]?
    private(set) var firstResult: MemoryTextComparison.Result?
    private(set) var input = MemoryInputMode.fullWords
    private struct Checked {
        var reading: [MemoryTextComparison.Word]
        var result: MemoryTextComparison.Result
        var isFirst: Bool
    }
    private var checks: [MemoryInputMode: Checked] = [:]
    private var revisions: [MemoryInputMode: Int] = [:]
    private var firstInput: MemoryInputMode?
    private var firstRevision = 0
    private var firstLetterSlipFloor = 0
    var result: MemoryTextComparison.Result? { checks[input]?.result }
    var reading: [MemoryTextComparison.Word] { checks[input]?.reading ?? [] }
    var showingFirst: Bool { checks[input]?.isFirst ?? false }
    private(set) var revealed = false
    /// True once the Active Recall Cloze scaffold exposed text or peeked a hidden word during this attempt.
    /// Persists across retries and mode switches so scaffolded recall never suggests an unassisted "Good"/"Easy".
    private(set) var scaffoldAssisted = false
    init(target: String) { self.target = target }
    var suggestedGrade: String? {
        if let firstResult {
            guard var grade = firstResult.suggestedGrade(revealed: revealed) else { return nil }
            if grade != "again", firstLetterSlipFloor > 0 {
                let floor = firstLetterSlipFloor <= max(1, Int((Double(firstResult.target.count) * 0.1).rounded())) ? "hard" : "again"
                grade = floor == "again" ? floor : (grade == "good" || grade == "easy" ? floor : grade)
            }
            if scaffoldAssisted, grade == "good" || grade == "easy" {
                grade = "hard"
            }
            return grade
        }
        return revealed ? "again" : nil
    }
    var finished: Bool { result != nil || revealed }

    /// A view transition only selects the cached check; it is not a new recall attempt.
    mutating func select(_ mode: MemoryInputMode) { input = mode }

    mutating func markScaffoldAssisted() { scaffoldAssisted = true }

    mutating func check(_ words: [MemoryTextComparison.Word], comparison: MemoryTextComparison.Result? = nil,
                        from mode: MemoryInputMode? = nil) {
        // Editing explicitly calls rewrite. Rechecking unchanged input preserves the
        // actual reading the author confirmed, including fixes that changed token count.
        guard mode == nil || mode == input, checks[input] == nil else { return }
        let compared = comparison ?? MemoryTextComparison.compare(target: target, reading: words)
        if firstResult == nil {
            firstReading = words; firstResult = compared; firstInput = input; firstRevision = revisions[input, default: 0]
        }
        let sameAttempt = firstInput == input && firstRevision == revisions[input, default: 0]
        checks[input] = Checked(reading: words, result: compared, isFirst: sameAttempt)
    }
    mutating func reveal() { revealed = true }
    mutating func rewrite(_ mode: MemoryInputMode? = nil) {
        let mode = mode ?? input
        checks[mode] = nil; revisions[mode, default: 0] += 1
    }
    /// First-letter characters are checked as entered. An early slip also survives switching away.
    mutating func observeFirstLetters(words: [String], missed: Set<Int>, done: Bool) {
        if firstResult == nil { firstLetterSlipFloor = max(firstLetterSlipFloor, missed.count) }
        guard done else { return }
        let compared = MemoryTextComparison.Result(target: words.enumerated().map { (index: Int, word: String) in
            .init(index: index, original: word, status: missed.contains(index) ? .wrong : .matched, reading: "", inputIndices: [])
        }, extras: [])
        if firstResult == nil { firstResult = compared; firstInput = .firstLetters; firstRevision = revisions[.firstLetters, default: 0] }
        checks[.firstLetters] = Checked(reading: [], result: compared, isFirst: firstInput == .firstLetters)
    }
    /// Human correction of an unclear OCR word, not a second recall attempt.
    mutating func correctReading(at index: Int, to text: String) {
        correctReading(indices: [index], to: text)
    }
    mutating func correctReading(indices: [Int], to text: String) {
        let replacement = MemoryTextComparison.words(text).map { word -> MemoryTextComparison.Word in
            var word = word; word.boundariesConfirmed = true; return word
        }
        guard !replacement.isEmpty else { return }
        changeUnclear(indices) { words, range in words.replaceSubrange(range, with: replacement) }
    }
    /// Explicit confirmation of spacing, separate from confirming the actual reading/boundaries.
    mutating func confirmSpacing(indices: [Int]) {
        guard result?.spacingGroups.contains(indices) == true else { return }
        changeUnclear(indices) { words, range in for index in range { words[index].spacingConfirmed = true } }
    }
    private mutating func changeUnclear(_ indices: [Int], change: (inout [MemoryTextComparison.Word], Range<Int>) -> Void) {
        guard var checked = checks[input], let firstIndex = indices.first, let lastIndex = indices.last,
              indices == Array(firstIndex...lastIndex), checked.reading.indices.contains(firstIndex),
              checked.reading.indices.contains(lastIndex), checked.result.unclearGroups.contains(indices) else { return }
        let range = firstIndex..<(lastIndex + 1)
        change(&checked.reading, range)
        checked.result = MemoryTextComparison.compare(target: target, reading: checked.reading)
        checks[input] = checked
        if checked.isFirst, var first = firstReading, first.indices.contains(lastIndex),
           firstResult?.unclearGroups.contains(indices) == true {
            change(&first, range); firstReading = first
            firstResult = MemoryTextComparison.compare(target: target, reading: first)
        }
    }
}
