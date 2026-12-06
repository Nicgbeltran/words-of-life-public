import Foundation

/// What a note's tag field holds, as tags (idea 7 of docs/newcomer-walkthrough.md): commas
/// separate tags, a leading # is dropped (the chips and lists add their own), runs of spaces inside
/// a tag are one, and empty or repeated ones (ignoring case) are left out. Names are checked again
/// when they're saved (`StudyActions.cleanName`).
enum TagEntry {
    static func names(in text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",").compactMap { piece -> String? in
            let words = piece.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let name = String(words.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
            return name
        }
    }

    /// The study's tags not on the note yet, for the field's menu, in name order.
    static func others(_ all: [String], on note: [String]) -> [String] {
        let have = Set(note.map { $0.lowercased() })
        return all.filter { !have.contains($0.lowercased()) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
