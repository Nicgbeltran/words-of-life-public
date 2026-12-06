import Foundation

/// Word-level comparison and OT-in-NT Synopsis loader (Wave 3, Decision 211).
/// 100% read-only over `library.sqlite3` and the local NASB95 `Library`; runs off the main actor.
enum SynopsisDiff {
    enum Highlight: Hashable, Sendable {
        /// Neutral punctuation, whitespace, or common function word ("the", "and", "of"...).
        case neutral
        /// Content word shared across parallel columns (or shared by NT and OT NASB95).
        case shared
        /// Content word unique to this column / account.
        case unique
        /// NT word that matches Brenton's Septuagint (LXX) English rather than the Hebrew/NASB95 OT wording.
        case matchesLXX
    }

    struct Token: Hashable, Sendable {
        var text: String
        var highlight: Highlight
    }

    /// Common English function words kept visually neutral so theological & narrative differences pop cleanly.
    static let stopWords: Set<String> = [
        "the", "and", "of", "to", "in", "a", "an", "that", "for", "is", "with", "he", "his", "it",
        "be", "not", "by", "you", "your", "they", "them", "their", "we", "our", "us", "i", "me", "my",
        "this", "these", "those", "from", "on", "at", "as", "are", "was", "were", "will", "shall",
        "have", "has", "had", "do", "does", "did", "who", "whom", "which", "what", "when", "where",
        "there", "then", "into", "out", "up", "him", "her", "she", "its", "or", "so", "but", "if",
        "no", "nor", "upon", "unto", "all", "one", "unto", "also", "now", "has", "been", "said",
    ]

    /// Normalizes a word token for cross-column comparison (lowercased, basic plural/suffix stripping).
    nonisolated static func stem(_ raw: String) -> String {
        let lower = raw.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard lower.count >= 2 else { return lower }
        if lower.count > 4, lower.hasSuffix("ing") { return String(lower.dropLast(3)) }
        if lower.count > 4, lower.hasSuffix("ed") { return String(lower.dropLast(2)) }
        if lower.count > 3, lower.hasSuffix("es") { return String(lower.dropLast(2)) }
        if lower.count > 3, lower.hasSuffix("s"), !lower.hasSuffix("ss") { return String(lower.dropLast(1)) }
        return lower
    }

    /// Splits text into alternating word and non-word (whitespace/punctuation) pieces preserving exact characters.
    nonisolated static func splitPieces(_ text: String) -> [(piece: String, isWord: Bool)] {
        var out: [(String, Bool)] = []
        var current = ""
        var inWord: Bool?
        for ch in text {
            let wordChar = ch.isLetter || ch.isNumber || ch == "'" || ch == "\u{2019}"
            if let prev = inWord, prev != wordChar {
                out.append((current, prev))
                current = String(ch)
                inWord = wordChar
            } else {
                current.append(ch)
                inWord = wordChar
            }
        }
        if !current.isEmpty, let prev = inWord {
            out.append((current, prev))
        }
        return out
    }

    /// Computes normalized content-word stems present in a passage string.
    nonisolated static func contentStems(in text: String) -> Set<String> {
        var set = Set<String>()
        for (piece, isWord) in splitPieces(text) where isWord {
            let lower = piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard lower.count >= 2, !stopWords.contains(lower) else { continue }
            set.insert(stem(lower))
        }
        return set
    }

    /// Multi-column Gospel Harmony comparison: given the full concatenated text of each Gospel column,
    /// computes how many columns contain each content stem, and highlights each verse's tokens as
    /// `.shared` (present in >= 2 columns) vs `.unique` (only in this Gospel column).
    nonisolated static func columnFrequencies(for columnTexts: [String]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for text in columnTexts {
            for s in contentStems(in: text) {
                counts[s, default: 0] += 1
            }
        }
        return counts
    }

    nonisolated static func highlightColumnText(_ text: String, frequencies: [String: Int], totalColumns: Int) -> [Token] {
        guard totalColumns >= 2 else { return [Token(text: text, highlight: .neutral)] }
        return splitPieces(text).map { piece, isWord in
            guard isWord else { return Token(text: piece, highlight: .neutral) }
            let lower = piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard lower.count >= 2, !stopWords.contains(lower) else { return Token(text: piece, highlight: .neutral) }
            let count = frequencies[stem(lower)] ?? 1
            return Token(text: piece, highlight: count >= 2 ? .shared : .unique)
        }
    }

    /// 3-way OT-in-NT Synopsis comparison: highlights words in the source (NT) passage as:
    /// - `.shared` when matching the parallel OT NASB95 wording
    /// - `.matchesLXX` when matching Brenton's Septuagint English where OT NASB95 differs
    /// - `.unique` when distinctive to the NT quotation
    struct ThreeWayResult: Hashable, Sendable {
        var sourceTokens: [Token]
        var parallelTokens: [Token]
        var lxxTokens: [Token]
        var sharedCount: Int
        var lxxOnlyCount: Int
        var uniqueCount: Int
    }

    nonisolated static func compareThreeWay(source: String, parallel: String, lxxEnglish: String) -> ThreeWayResult {
        let sourceStems = contentStems(in: source)
        let parallelStems = contentStems(in: parallel)
        let lxxStems = contentStems(in: lxxEnglish)

        var sharedCount = 0
        var lxxOnlyCount = 0
        var uniqueCount = 0

        let sourceTokens: [Token] = splitPieces(source).map { piece, isWord in
            guard isWord else { return Token(text: piece, highlight: .neutral) }
            let lower = piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard lower.count >= 2, !stopWords.contains(lower) else { return Token(text: piece, highlight: .neutral) }
            let s = stem(lower)
            if parallelStems.contains(s) {
                sharedCount += 1
                return Token(text: piece, highlight: .shared)
            } else if !lxxStems.isEmpty, lxxStems.contains(s) {
                lxxOnlyCount += 1
                return Token(text: piece, highlight: .matchesLXX)
            } else {
                uniqueCount += 1
                return Token(text: piece, highlight: .unique)
            }
        }

        let parallelTokens: [Token] = splitPieces(parallel).map { piece, isWord in
            guard isWord else { return Token(text: piece, highlight: .neutral) }
            let lower = piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard lower.count >= 2, !stopWords.contains(lower) else { return Token(text: piece, highlight: .neutral) }
            let s = stem(lower)
            return Token(text: piece, highlight: sourceStems.contains(s) ? .shared : .unique)
        }

        let lxxTokens: [Token] = splitPieces(lxxEnglish).map { piece, isWord in
            guard isWord else { return Token(text: piece, highlight: .neutral) }
            let lower = piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard lower.count >= 2, !stopWords.contains(lower) else { return Token(text: piece, highlight: .neutral) }
            let s = stem(lower)
            if sourceStems.contains(s) && !parallelStems.contains(s) {
                return Token(text: piece, highlight: .matchesLXX)
            } else if sourceStems.contains(s) {
                return Token(text: piece, highlight: .shared)
            } else {
                return Token(text: piece, highlight: .unique)
            }
        }

        return ThreeWayResult(
            sourceTokens: sourceTokens,
            parallelTokens: parallelTokens,
            lxxTokens: lxxTokens,
            sharedCount: sharedCount,
            lxxOnlyCount: lxxOnlyCount,
            uniqueCount: uniqueCount
        )
    }
}

/// Side-by-side Synopsis report built off the main actor for a passage and its UBS parallels + Brenton LXX.
enum OTInNTSynopsis {
    struct ParallelRow: Identifiable, Hashable, Sendable {
        var id: String
        var setLabel: String
        var ref: OpenLibrary.Ref
        var parallelVerses: [(chapter: Int, verse: Int, text: String)]
        var lxxVerses: [OpenLibrary.SeptuagintVerse]
        var diff: SynopsisDiff.ThreeWayResult

        var hasLXX: Bool { !lxxVerses.isEmpty }
        var lxxEnglishJoined: String { lxxVerses.map(\.english).filter { !$0.isEmpty }.joined(separator: " ") }
        var lxxGreekJoined: String { lxxVerses.map(\.greek).filter { !$0.isEmpty }.joined(separator: " ") }

        static func == (lhs: ParallelRow, rhs: ParallelRow) -> Bool {
            lhs.id == rhs.id && lhs.setLabel == rhs.setLabel && lhs.ref == rhs.ref && lhs.diff == rhs.diff
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
            hasher.combine(setLabel)
            hasher.combine(ref)
        }
    }

    struct Report: Sendable {
        var book: String
        var chapter: Int
        var start: Int
        var end: Int
        var sourceLabel: String
        var sourceVerses: [(verse: Int, text: String)]
        var harmonySections: [OpenLibrary.HarmonySection]
        var rows: [ParallelRow]
        var licence: String
    }

    private static let otBooks: Set<String> = Set(OpenLibrary.septuagintNames.values)

    nonisolated static func load(
        book: String,
        chapter: Int,
        start: Int,
        end: Int,
        openLibrary: OpenLibrary,
        library: Library
    ) -> Report {
        let clampedStart = max(1, start)
        let clampedEnd = max(clampedStart, end)
        let sourceLabel = clampedStart == clampedEnd
            ? "\(book) \(chapter):\(clampedStart)"
            : "\(book) \(chapter):\(clampedStart)–\(clampedEnd)"

        let rawSource = library.verses(book, chapter, clampedStart, clampedEnd, 40)
        let sourceVerses = rawSource.map { ($0.verse, $0.text) }
        let sourceJoined = sourceVerses.map(\.1).joined(separator: " ")

        let harmony = openLibrary.harmonySections(book: book, chapter: chapter, start: clampedStart, end: clampedEnd)
        let sets = openLibrary.parallels(book: book, chapter: chapter, start: clampedStart, end: clampedEnd)
        var rows: [ParallelRow] = []
        var seen = Set<String>()

        for set in sets {
            for ref in set.refs {
                let rowKey = "\(set.here)|\(ref.book)|\(ref.start)|\(ref.finish)"
                guard seen.insert(rowKey).inserted else { continue }
                let loaded = OpenLibrary.verses(of: ref, most: 24) { b, c, s, e, m in
                    library.verses(b, c, s, e, m)
                }
                let pVerses = loaded.map { ($0.chapter, $0.verse.verse, $0.verse.text) }
                let parallelJoined = pVerses.map(\.2).joined(separator: " ")

                // Load Brenton Septuagint when either the parallel passage or the source is an Old Testament book.
                let sourceIsOT = otBooks.contains(book)
                let parallelIsOT = otBooks.contains(ref.book)
                var lxxVerses: [OpenLibrary.SeptuagintVerse] = []
                if parallelIsOT {
                    let (c1, v1) = OpenLibrary.unposition(ref.start)
                    let (c2, v2) = OpenLibrary.unposition(ref.finish)
                    let firstV = max(1, v1)
                    let lastV = c1 == c2 ? max(firstV, v2) : min(firstV + 12, 999)
                    lxxVerses = openLibrary.septuagintVerses(book: ref.book, chapter: c1, start: firstV, end: lastV)
                } else if sourceIsOT {
                    lxxVerses = openLibrary.septuagintVerses(book: book, chapter: chapter, start: clampedStart, end: clampedEnd)
                }

                let lxxEnglish = lxxVerses.map(\.english).filter { !$0.isEmpty }.joined(separator: " ")
                let diff: SynopsisDiff.ThreeWayResult
                if sourceIsOT && !parallelIsOT && !lxxEnglish.isEmpty {
                    // Opened from the OT looking at an NT quotation: treat the NT parallel as the quoting text
                    // so words where the NT follows Brenton LXX over the Hebrew/NASB95 OT highlight as `.matchesLXX`.
                    let reversed = SynopsisDiff.compareThreeWay(source: parallelJoined, parallel: sourceJoined, lxxEnglish: lxxEnglish)
                    diff = SynopsisDiff.ThreeWayResult(
                        sourceTokens: reversed.parallelTokens,
                        parallelTokens: reversed.sourceTokens,
                        lxxTokens: reversed.lxxTokens,
                        sharedCount: reversed.sharedCount,
                        lxxOnlyCount: reversed.lxxOnlyCount,
                        uniqueCount: reversed.uniqueCount
                    )
                } else {
                    diff = SynopsisDiff.compareThreeWay(source: sourceJoined, parallel: parallelJoined, lxxEnglish: lxxEnglish)
                }

                rows.append(ParallelRow(
                    id: rowKey,
                    setLabel: set.here.isEmpty ? sourceLabel : set.here,
                    ref: ref,
                    parallelVerses: pVerses,
                    lxxVerses: lxxVerses,
                    diff: diff
                ))
            }
        }

        var credits = [openLibrary.licence(kind: "parallels")].filter { !$0.isEmpty }
        if rows.contains(where: \.hasLXX) {
            let lxxCredit = openLibrary.licence(kind: "septuagint")
            if !lxxCredit.isEmpty { credits.append(lxxCredit) }
        }

        return Report(
            book: book,
            chapter: chapter,
            start: clampedStart,
            end: clampedEnd,
            sourceLabel: sourceLabel,
            sourceVerses: sourceVerses,
            harmonySections: harmony,
            rows: rows,
            licence: credits.joined(separator: " ")
        )
    }
}
