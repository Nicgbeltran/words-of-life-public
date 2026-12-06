import Foundation

struct PrayerSharingPreview: Equatable {
    let audience: String
    let words: String
    let redactedTerms: [String]

    static func make(source: String, selected: String, audience: String, redactions: [String]) throws -> Self {
        guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, source.contains(selected),
              selected.count <= Prayers.bodyLimit else {
            throw StudyActions.Problem.message("Paste only the exact words you selected from this request")
        }
        let audience = audience.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !audience.isEmpty, audience.count <= 300 else { throw StudyActions.Problem.message("Name the intended audience before previewing") }
        let trimmed: [String] = redactions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let unique: Set<String> = Set(trimmed.filter { !$0.isEmpty })
        let terms: [String] = unique.sorted { (left: String, right: String) -> Bool in
            if left.count == right.count { return left < right }
            return left.count > right.count
        }
        var words = selected
        for term in terms { words = words.replacingOccurrences(of: term, with: "[redacted]", options: [.caseInsensitive, .literal]) }
        return Self(audience: audience, words: words, redactedTerms: terms)
    }
}
