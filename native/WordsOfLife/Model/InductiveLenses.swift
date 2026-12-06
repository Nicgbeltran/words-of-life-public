import Foundation

/// Non-destructive inductive study lenses drawn over a Bible chapter without creating any `Mark`
/// rows in the study (Wave 2, Decision 210). Stored purely as view settings in `AppModel.viewDefaults`.
struct InductiveLens: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int

    /// Repeated Greek/Hebrew lemmas occurring 2+ times in the chapter (skipping common particles).
    static let repeatedWords = InductiveLens(rawValue: 1 << 0)
    /// Logical discourse connectors & transitions ("therefore", "because", "but", "so that", "if"…).
    static let conjunctions = InductiveLens(rawValue: 1 << 1)
    /// Direct speech spans by speaker (from MACULA `speeches` in `linguistics.sqlite3`).
    static let speakers = InductiveLens(rawValue: 1 << 2)
    /// Old Testament quotations & strong allusions in New Testament chapters (NASB95 small-caps & parallels).
    static let otQuotes = InductiveLens(rawValue: 1 << 3)

    static let all: [Kind] = [.repeatedWords, .conjunctions, .speakers, .otQuotes]

    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case repeatedWords, conjunctions, speakers, otQuotes
        var id: String { rawValue }
        var option: InductiveLens {
            switch self {
            case .repeatedWords: .repeatedWords
            case .conjunctions: .conjunctions
            case .speakers: .speakers
            case .otQuotes: .otQuotes
            }
        }
        var title: String {
            switch self {
            case .repeatedWords: "Repeated words"
            case .conjunctions: "Connectors"
            case .speakers: "Speakers"
            case .otQuotes: "OT quotes"
            }
        }
        var icon: String {
            switch self {
            case .repeatedWords: "repeat"
            case .conjunctions: "arrow.triangle.branch"
            case .speakers: "quote.bubble"
            case .otQuotes: "text.quote"
            }
        }
        var summary: String {
            switch self {
            case .repeatedWords: "Repeated Greek & Hebrew lemmas in this chapter"
            case .conjunctions: "Logical transitions (therefore, because, but, so that, if…)"
            case .speakers: "Direct speech tinted by who is speaking"
            case .otQuotes: "Old Testament quotations in New Testament chapters"
            }
        }
    }
}

/// Visual span painted non-destructively onto `ChapterLayout` outside user `Mark` highlights.
struct LensSpan: Hashable, Sendable {
    enum Style: String, Hashable, Sendable {
        case wash
        case underline
        case boldTint
    }
    var verse: Int
    /// UTF-16 range within the verse's text.
    var location: Int
    var length: Int
    /// Palette color key matching `ChapterLayout.highlightColors` ("gold", "blue", "green", "rose", "purple", "orange").
    var color: String
    var style: Style
    var label: String

    var range: NSRange { NSRange(location: location, length: length) }
}

/// Chip shown in `InductiveLensBar` for the active chapter.
struct LensLegendItem: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var count: Int
    var color: String
    var kind: InductiveLens.Kind
    /// Optional Strong's stem (e.g. "G0026") for solo-focusing one repeated lemma across the chapter.
    var focusKey: String?
}

struct ChapterLensOverlay: Hashable, Sendable {
    var spans: [LensSpan] = []
    var legend: [LensLegendItem] = []
    var key: String = ""
    var isEmpty: Bool { spans.isEmpty && legend.isEmpty }
}

enum InductiveLenses {
    static let storageKey = "reader.inductiveLenses"

    /// Distinct gentle palette colors assigned to repeated lemmas and speakers.
    static let palette = ["gold", "blue", "green", "rose", "purple", "orange"]

    /// True when any active lens reads SQLite (`nasb_align.sqlite3`, `wordstudy.sqlite3`, `linguistics.sqlite3`)
    /// and should therefore run on a worker task rather than synchronously on the main actor.
    nonisolated static func needsDatabase(_ lenses: InductiveLens) -> Bool {
        lenses.contains(.repeatedWords) || lenses.contains(.speakers)
    }

    /// Ultra-common Greek & Hebrew function words (articles, conjunctions, prepositions, pronouns, "be")
    /// excluded from the repeated-lemma lens so theological/theme words surface cleanly.
    static let ignoredStrongs: Set<String> = [
        "G3588", "G2532", "G0846", "G1722", "G1161", "G1519", "G3754", "G3756", "G1063", "G5100", "G5101",
        "G1909", "G4314", "G1223", "G1537", "G3326", "G2596", "G4012", "G0575", "G3844", "G5259",
        "G1510", "G1473", "G4771", "G3778", "G3739", "G3956", "G0235", "G1487", "G3303", "G3767",
        "G5037", "G3361", "G2443", "G5613", "G3004", "G2228", "G3752", "G1437", "G2531",
        "H0853", "H9009", "H9002", "H9001", "H9003", "H4480", "H0413", "H5921", "H3588", "H0834",
        "H3808", "H3605", "H1931", "H0589", "H0595", "H0859", "H2088", "H0518", "H1571", "H1961", "H0559",
    ]

    /// English stop words excluded when falling back to English repeated-word detection.
    static let ignoredEnglish: Set<String> = [
        "the", "and", "of", "to", "in", "a", "that", "for", "is", "with", "he", "his", "it", "be", "not", "by",
        "you", "your", "they", "them", "their", "we", "our", "us", "i", "me", "my", "this", "these", "those",
        "from", "on", "at", "as", "are", "was", "were", "will", "shall", "have", "has", "had", "do", "does",
        "did", "all", "who", "whom", "which", "what", "when", "where", "there", "then", "into", "out", "up",
        "him", "her", "she", "its", "or", "an", "so", "but", "if", "no", "nor", "upon", "unto", "said", "one",
    ]

    /// Ordered discourse connectors (multi-word phrases first so longest match wins).
    private static let connectorPatterns: [(phrase: String, label: String, color: String)] = [
        ("for this reason", "Inference", "blue"),
        ("in order that", "Purpose", "purple"),
        ("so that", "Purpose", "purple"),
        ("even though", "Concession", "rose"),
        ("nevertheless", "Contrast", "rose"),
        ("consequently", "Inference", "blue"),
        ("therefore", "Inference", "blue"),
        ("because", "Ground", "green"),
        ("although", "Concession", "rose"),
        ("however", "Contrast", "rose"),
        ("whereas", "Contrast", "rose"),
        ("unless", "Condition", "orange"),
        ("though", "Concession", "rose"),
        ("since", "Ground", "green"),
        ("hence", "Inference", "blue"),
        ("thus", "Inference", "blue"),
        ("yet", "Contrast", "rose"),
        ("but", "Contrast", "rose"),
        ("if", "Condition", "orange"),
        ("for", "Ground", "green"),
    ]

    private static let connectorRegex: NSRegularExpression? = {
        let alts = connectorPatterns.map { NSRegularExpression.escapedPattern(for: $0.phrase) }.joined(separator: "|")
        return try? NSRegularExpression(pattern: "\\b(?:\(alts))\\b", options: [.caseInsensitive])
    }()

    private static let ntBooks: Set<String> = [
        "Matthew", "Mark", "Luke", "John", "Acts", "Romans", "1 Corinthians", "2 Corinthians",
        "Galatians", "Ephesians", "Philippians", "Colossians", "1 Thessalonians", "2 Thessalonians",
        "1 Timothy", "2 Timothy", "Titus", "Philemon", "Hebrews", "James", "1 Peter", "2 Peter",
        "1 John", "2 John", "3 John", "Jude", "Revelation",
    ]

    /// Computes the non-destructive visual overlay for the displayed chapter given the active lenses
    /// and optional solo-focused lemma key. `isStudyBible` gates NASB95-aligned spans (Greek/Hebrew
    /// lemma alignment & speaker word spans) so other translations never receive mismatched offsets.
    nonisolated static func compute(
        chapter: Library.Chapter,
        lenses: InductiveLens,
        focusedLemma: String? = nil,
        isStudyBible: Bool = true,
        reference: ReferenceData,
        syntax: SyntaxData
    ) -> ChapterLensOverlay {
        guard !lenses.isEmpty else { return ChapterLensOverlay() }

        var spans: [LensSpan] = []
        var legend: [LensLegendItem] = []

        // Load NASB95 word alignment once when needed on the study Bible.
        let needsAlignment = isStudyBible && (lenses.contains(.repeatedWords) || lenses.contains(.speakers))
        let alignment = needsAlignment
            ? reference.nasbChapterLinks(
                book: chapter.book,
                chapter: chapter.chapter,
                texts: Dictionary(uniqueKeysWithValues: chapter.verses.filter { !$0.missing }.map { ($0.number, $0.text) })
            )
            : nil

        // 1. Repeated Greek/Hebrew lemmas (counting distinct original `(verse, position)` occurrences
        //    so a single Greek/Hebrew word translated by two English words counts as 1, not 2).
        if lenses.contains(.repeatedWords) {
            if isStudyBible, let alignment, !alignment.verses.isEmpty {
                let wordsByVerse = reference.chapterWords(book: chapter.book, chapter: chapter.chapter)
                var distinctPositions: [String: Set<Int>] = [:]
                var paintRanges: [String: [(verse: Int, range: NSRange)]] = [:]
                var displayForStrong: [String: (lemma: String, gloss: String)] = [:]

                for verse in chapter.verses where !verse.missing {
                    guard let links = alignment.verses[verse.number], !links.isEmpty else { continue }
                    let wordRanges = NasbWords.words(in: verse.text)
                    let origByPos = Dictionary((wordsByVerse[verse.number] ?? []).map { ($0.position, $0) }, uniquingKeysWith: { a, _ in a })
                    for (wordIdx, link) in links {
                        guard wordIdx >= 0, wordIdx < wordRanges.count else { continue }
                        let stem = strongStem(link.strong)
                        guard !stem.isEmpty, !ignoredStrongs.contains(stem) else { continue }
                        let origKey = (verse.number << 16) | max(0, link.position)
                        distinctPositions[stem, default: []].insert(origKey)
                        paintRanges[stem, default: []].append((verse.number, wordRanges[wordIdx]))
                        if displayForStrong[stem] == nil, let orig = origByPos[link.position] {
                            let label = !orig.translit.isEmpty ? orig.translit : (!orig.lemma.isEmpty ? orig.lemma : orig.gloss)
                            displayForStrong[stem] = (label, orig.gloss)
                        }
                    }
                }

                let ranked = distinctPositions
                    .filter { $0.value.count >= 2 }
                    .sorted { lhs, rhs in
                        if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
                        return lhs.key < rhs.key
                    }
                    .prefix(palette.count)

                for (idx, item) in ranked.enumerated() {
                    let color = palette[idx % palette.count]
                    let info = displayForStrong[item.key]
                    let title: String
                    if let info, !info.lemma.isEmpty, !info.gloss.isEmpty {
                        title = "\(info.lemma) (\(info.gloss))"
                    } else if let info, !info.lemma.isEmpty {
                        title = info.lemma
                    } else {
                        title = item.key
                    }
                    legend.append(LensLegendItem(id: "lemma:\(item.key)", title: title, count: item.value.count,
                                                 color: color, kind: .repeatedWords, focusKey: item.key))
                    if let focus = focusedLemma, focus != item.key { continue }
                    for hit in paintRanges[item.key] ?? [] {
                        spans.append(LensSpan(verse: hit.verse, location: hit.range.location, length: hit.range.length,
                                              color: color, style: .wash, label: title))
                    }
                }
            } else {
                // Clean English repeated-word fallback (when alignment isn't installed or reading another translation).
                var occurrences: [String: [(verse: Int, range: NSRange)]] = [:]
                for verse in chapter.verses where !verse.missing {
                    let ns = verse.text as NSString
                    for r in NasbWords.words(in: verse.text) {
                        let word = ns.substring(with: r).lowercased()
                        guard word.count >= 4, !ignoredEnglish.contains(word) else { continue }
                        occurrences[word, default: []].append((verse.number, r))
                    }
                }
                let ranked = occurrences
                    .filter { $0.value.count >= 3 }
                    .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
                    .prefix(palette.count)
                for (idx, item) in ranked.enumerated() {
                    let color = palette[idx % palette.count]
                    legend.append(LensLegendItem(id: "word:\(item.key)", title: item.key, count: item.value.count,
                                                 color: color, kind: .repeatedWords, focusKey: item.key))
                    if let focus = focusedLemma, focus != item.key { continue }
                    for hit in item.value {
                        spans.append(LensSpan(verse: hit.verse, location: hit.range.location, length: hit.range.length,
                                              color: color, style: .wash, label: item.key))
                    }
                }
            }
        }

        // 2. Logical discourse connectors & transitions (computed against the displayed chapter text).
        if lenses.contains(.conjunctions), let regex = connectorRegex {
            var countsByCategory: [String: (count: Int, color: String)] = [:]
            let lookup = Dictionary(uniqueKeysWithValues: connectorPatterns.map { ($0.phrase, ($0.label, $0.color)) })
            for verse in chapter.verses where !verse.missing {
                let ns = verse.text as NSString
                for match in regex.matches(in: verse.text, range: NSRange(location: 0, length: ns.length)) {
                    let matched = ns.substring(with: match.range).lowercased()
                    guard let info = lookup[matched] else { continue }
                    spans.append(LensSpan(verse: verse.number, location: match.range.location, length: match.range.length,
                                          color: info.1, style: .boldTint, label: info.0))
                    var entry = countsByCategory[info.0] ?? (0, info.1)
                    entry.count += 1
                    countsByCategory[info.0] = entry
                }
            }
            for (label, info) in countsByCategory.sorted(by: { $0.value.count > $1.value.count }) {
                legend.append(LensLegendItem(id: "conn:\(label)", title: label, count: info.count,
                                             color: info.color, kind: .conjunctions, focusKey: nil))
            }
        }

        // 3. Direct speech spans by speaker (MACULA `speeches`, preserving word boundaries & multiple speakers per verse).
        if lenses.contains(.speakers), isStudyBible {
            let speeches = syntax.chapterSpeakers(book: chapter.book, chapter: chapter.chapter)
            if !speeches.isEmpty {
                var speakerOrder: [String] = []
                var counts: [String: Int] = [:]
                for s in speeches {
                    if !speakerOrder.contains(s.speaker) { speakerOrder.append(s.speaker) }
                    counts[s.speaker, default: 0] += 1
                }
                let colorForSpeaker = Dictionary(uniqueKeysWithValues: speakerOrder.enumerated().map {
                    ($0.element, palette[$0.offset % palette.count])
                })
                let verseByNum = Dictionary(uniqueKeysWithValues: chapter.verses.map { ($0.number, $0) })
                let speakersPerVerse = Dictionary(grouping: speeches, by: \.verse)

                for (verseNum, entries) in speakersPerVerse.sorted(by: { $0.key < $1.key }) {
                    guard let verse = verseByNum[verseNum], !verse.missing else { continue }
                    let wordRanges = NasbWords.words(in: verse.text)
                    let links = alignment?.verses[verseNum]

                    if let links, !links.isEmpty, !wordRanges.isEmpty {
                        // Map each speaker's MACULA original positions to exact aligned NASB95 word spans
                        // (merging adjacent spoken words so narration and other speakers stay untouched).
                        for entry in entries {
                            let matchedWordIndices = links
                                .filter { entry.positions.contains($0.value.position) }
                                .map(\.key)
                                .filter { $0 >= 0 && $0 < wordRanges.count }
                                .sorted()
                            guard !matchedWordIndices.isEmpty else { continue }
                            let color = colorForSpeaker[entry.speaker] ?? "blue"
                            for run in contiguousRanges(indices: matchedWordIndices, wordRanges: wordRanges) {
                                spans.append(LensSpan(verse: verseNum, location: run.location, length: run.length,
                                                      color: color, style: .underline, label: entry.speaker))
                            }
                        }
                    }
                    // When alignment isn't available for this verse, omit word-level painting rather than
                    // mis-attributing narration to a speaker; the legend still lists the chapter's speakers.
                }

                for speaker in speakerOrder.prefix(6) {
                    legend.append(LensLegendItem(id: "speaker:\(speaker)", title: speaker, count: counts[speaker] ?? 0,
                                                 color: colorForSpeaker[speaker] ?? "blue", kind: .speakers, focusKey: nil))
                }
            }
        }

        // 4. Old Testament quotations in New Testament chapters (NASB95 small-caps runs excluding bare LORD/GOD).
        if lenses.contains(.otQuotes), isStudyBible, ntBooks.contains(chapter.book) {
            var quoteCount = 0
            for verse in chapter.verses where !verse.missing {
                let runs = otQuotationRanges(in: verse.text)
                for r in runs {
                    quoteCount += 1
                    spans.append(LensSpan(verse: verse.number, location: r.location, length: r.length,
                                          color: "orange", style: .wash, label: "OT quote"))
                }
            }
            if quoteCount > 0 {
                legend.append(LensLegendItem(id: "ot:quotes", title: "OT quotes", count: quoteCount,
                                             color: "orange", kind: .otQuotes, focusKey: nil))
            }
        }

        let key = "lens:\(lenses.rawValue):\(isStudyBible ? 1 : 0):\(focusedLemma ?? ""):\(spans.count)"
        return ChapterLensOverlay(spans: spans, legend: legend, key: key)
    }

    /// Merges adjacent word indices (allowing a 1-word gap for unaligned English function words inside a quote)
    /// into contiguous UTF-16 `NSRange`s.
    private nonisolated static func contiguousRanges(indices: [Int], wordRanges: [NSRange]) -> [NSRange] {
        guard let firstIdx = indices.first else { return [] }
        var runs: [NSRange] = []
        var runStart = wordRanges[firstIdx].location
        var runEnd = NSMaxRange(wordRanges[firstIdx])
        var prevIdx = firstIdx
        for idx in indices.dropFirst() {
            let r = wordRanges[idx]
            if idx <= prevIdx + 2 {
                runEnd = max(runEnd, NSMaxRange(r))
            } else {
                runs.append(NSRange(location: runStart, length: runEnd - runStart))
                runStart = r.location
                runEnd = NSMaxRange(r)
            }
            prevIdx = idx
        }
        runs.append(NSRange(location: runStart, length: runEnd - runStart))
        return runs
    }

    /// Normalizes a STEPBible/MACULA Strong's code to its 5-character stem ("G0026a" -> "G0026").
    nonisolated static func strongStem(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count >= 2, let first = trimmed.first, first == "G" || first == "H" else { return "" }
        let digits = trimmed.dropFirst().prefix(while: \.isNumber)
        guard !digits.isEmpty, let num = Int(digits) else { return "" }
        return String(format: "%c%04d", first.asciiValue ?? 71, num)
    }

    /// Detects contiguous NASB95 ALL-CAPS Old Testament quotation spans (2+ words, excluding bare LORD / GOD).
    nonisolated static func otQuotationRanges(in verseText: String) -> [NSRange] {
        let smallCaps = ReadingStyle.smallCapitalRanges(in: verseText)
        guard !smallCaps.isEmpty else { return [] }
        let ns = verseText as NSString
        var merged: [NSRange] = []
        for raw in smallCaps {
            var start = raw.location
            let end = NSMaxRange(raw)
            if start > 0 {
                let prev = ns.substring(with: NSRange(location: start - 1, length: 1))
                if prev.first?.isUppercase == true { start -= 1 }
            }
            let r = NSRange(location: start, length: end - start)
            if let last = merged.last {
                let gap = NSRange(location: NSMaxRange(last), length: max(0, r.location - NSMaxRange(last)))
                let between = gap.length > 0 ? ns.substring(with: gap) : ""
                if !between.contains(where: \.isLowercase) && gap.length <= 6 {
                    merged[merged.count - 1] = NSRange(location: last.location, length: NSMaxRange(r) - last.location)
                    continue
                }
            }
            merged.append(r)
        }
        return merged.filter { r in
            let snippet = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            let words = snippet.split { !$0.isLetter }
            guard words.count >= 2 else { return false }
            let upper = snippet.uppercased()
            if upper == "LORD GOD" || upper == "GOD LORD" { return false }
            return true
        }
    }
}

extension SyntaxData {
    struct ChapterSpeech: Hashable, Sendable {
        var verse: Int
        var speaker: String
        /// STEPBible / MACULA original-word positions spoken by `speaker` in this verse.
        var positions: Set<Int>
    }

    /// Direct speech spans per `(verse, speaker)` for a chapter from `linguistics.sqlite3`,
    /// preserving multiple speakers in a single verse and each speaker's exact original-word positions.
    /// The `speeches_start` range scan is bounded strictly to the current Bible book (`bookStart..hi`),
    /// so earlier books are never scanned.
    nonisolated func chapterSpeakers(book: String, chapter: Int) -> [ChapterSpeech] {
        guard let db else { return [] }
        var units: [(verse: Int, id: Int, position: Int?)] = []
        var minID: Int?
        var maxID: Int?
        db.query("SELECT verse, id, position FROM units WHERE book=? AND chapter=? ORDER BY verse, id",
                 [book, chapter]) { r in
            let v = r.int(0), id = r.int(1), pos = r.optionalInt(2)
            units.append((v, id, pos))
            minID = minID.map { min($0, id) } ?? id
            maxID = maxID.map { max($0, id) } ?? id
        }
        guard let lo = minID, let hi = maxID else { return [] }
        // MACULA unit IDs encode BBCCCVVVWWWM (book * 10^10 + ...); speeches never span books.
        let bookStart = (lo / 10_000_000_000) * 10_000_000_000
        var speeches: [(start: Int, end: Int, speaker: String)] = []
        db.query("SELECT start, end, speaker FROM speeches WHERE start BETWEEN ? AND ? AND end>=? ORDER BY (end - start), start",
                 [bookStart, hi, lo]) { r in
            let sp = r.text(2).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sp.isEmpty else { return }
            speeches.append((r.int(0), r.int(1), sp))
        }
        guard !speeches.isEmpty else { return [] }

        // Assign each unit to its tightest overlapping speech (innermost quote wins per word, while
        // other speakers in the same verse retain their own units).
        struct Key: Hashable { var verse: Int; var speaker: String }
        var order: [Key] = []
        var positionsByKey: [Key: Set<Int>] = [:]
        for u in units {
            if let hit = speeches.first(where: { $0.start <= u.id && u.id <= $0.end }) {
                let k = Key(verse: u.verse, speaker: hit.speaker)
                if positionsByKey[k] == nil {
                    order.append(k)
                    positionsByKey[k] = []
                }
                if let pos = u.position {
                    positionsByKey[k]?.insert(pos)
                }
            }
        }
        return order.map { ChapterSpeech(verse: $0.verse, speaker: $0.speaker, positions: positionsByKey[$0] ?? []) }
    }
}
