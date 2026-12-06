import Foundation

/// Active Recall Cloze Deletion & Whole-Passage Recitation engine for Scripture memory
/// (Wave 5, Decision 213). Pure value types, deterministic masking per verse seed, zero side effects.
enum MemoryCloze {
    enum Level: String, CaseIterable, Identifiable, Hashable, Sendable {
        case reveal25 = "25%"
        case reveal50 = "50%"
        case reveal75 = "75%"
        case keyWords = "Key Words"
        case firstLetters = "First Letters"
        case blank = "Full Blank"

        var id: String { rawValue }
    }

    struct Token: Identifiable, Hashable, Sendable {
        var id: Int
        var text: String
        var isWord: Bool
        var hidden: Bool
        var hint: String
    }

    struct VerseSegment: Identifiable, Hashable, Sendable {
        var verse: Int
        var text: String
        var tokens: [Token]
        var id: Int { verse }
    }

    private static let functionWords: Set<String> = [
        "the", "and", "of", "to", "in", "a", "an", "that", "for", "is", "with", "he", "his", "it",
        "be", "not", "by", "you", "your", "they", "them", "their", "we", "our", "us", "i", "me", "my",
        "this", "these", "those", "from", "on", "at", "as", "are", "was", "were", "will", "shall",
        "have", "has", "had", "do", "does", "did", "who", "whom", "which", "what", "when", "where",
        "there", "then", "into", "out", "up", "him", "her", "she", "its", "or", "so", "but", "if",
        "no", "nor", "all", "one",
    ]

    /// Deterministic token masking for a verse at the chosen cloze deletion level.
    nonisolated static func mask(_ text: String, level: Level, seed: Int = 0) -> [Token] {
        let pieces = SynopsisDiff.splitPieces(text)
        var wordIdx = 0
        var out: [Token] = []
        out.reserveCapacity(pieces.count)

        for (i, item) in pieces.enumerated() {
            guard item.isWord else {
                out.append(Token(id: i, text: item.piece, isWord: false, hidden: false, hint: item.piece))
                continue
            }
            let lower = item.piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            let hash = abs((wordIdx &* 2654435761) ^ (seed &* 31) ^ lower.utf8.reduce(17) { ($0 &* 33) &+ Int($1) }) % 100
            let shouldHide: Bool
            switch level {
            case .reveal25: shouldHide = hash < 25
            case .reveal50: shouldHide = hash < 50
            case .reveal75: shouldHide = hash < 75
            case .keyWords: shouldHide = lower.count >= 4 && !functionWords.contains(lower)
            case .firstLetters: shouldHide = true
            case .blank: shouldHide = true
            }

            let hint: String
            if !shouldHide {
                hint = item.piece
            } else if level == .firstLetters, let first = item.piece.first {
                hint = String(first) + String(repeating: "·", count: max(1, min(6, item.piece.count - 1)))
            } else {
                hint = String(repeating: "_", count: max(3, min(10, item.piece.count)))
            }
            out.append(Token(id: i, text: item.piece, isWord: true, hidden: shouldHide, hint: hint))
            wordIdx += 1
        }
        return out
    }

    /// Whole-passage recitation helper: builds per-verse masked segments across a multi-verse passage.
    nonisolated static func passageSegments(
        verses: [(verse: Int, text: String)],
        level: Level
    ) -> [VerseSegment] {
        verses.map { v in
            VerseSegment(verse: v.verse, text: v.text, tokens: mask(v.text, level: level, seed: v.verse))
        }
    }

    /// Computes word-accuracy percentage between the user's recited/typed passage and the target Scripture text.
    nonisolated static func accuracy(expected: String, typed: String) -> (matched: Int, total: Int, ratio: Double) {
        let targetWords = SynopsisDiff.splitPieces(expected)
            .filter(\.isWord)
            .map { $0.piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
        let givenWords = SynopsisDiff.splitPieces(typed)
            .filter(\.isWord)
            .map { $0.piece.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
        guard !targetWords.isEmpty else { return (0, 0, 1.0) }
        var matched = 0
        var gi = 0
        for target in targetWords {
            // Allow a small lookahead window of 3 words so one skipped word doesn't cascade every following word.
            let end = min(givenWords.count, gi + 4)
            if let hit = (gi..<end).first(where: { givenWords[$0] == target }) {
                matched += 1
                gi = hit + 1
            }
        }
        return (matched, targetWords.count, Double(matched) / Double(targetWords.count))
    }
}
