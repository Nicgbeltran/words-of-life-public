import Foundation

extension AppModel {
    /// Search's Your notes (lane search, W1-76): what All notes lists for this filter, through the notes
    /// list's own matching (`notesMatching`, `highlightsMatching`: words and phrases, a passage typed,
    /// Where by the Bible's verses or a note's attachments), the newest first; at most `limit` as rows,
    /// with how many there are (the number "All N in Notes" opens). It runs once after a search is asked,
    /// as All notes does at each change; Ask my notes keeps its own matching on a worker.
    func searchNotes(_ filter: NoteFilter, limit: Int) -> (hits: [AskHit], total: Int) {
        guard !filter.query.trimmingCharacters(in: .whitespaces).isEmpty else { return ([], 0) }
        let notes = notesMatching([filter])[0].map { (when: $0.edited, target: AskSource.Target.note($0.note.uid)) }
        let marks = highlightsMatching([filter])[0].map { (when: $0.updatedAt, target: AskSource.Target.highlight($0.uid)) }
        let found = (notes + marks).sorted { $0.when > $1.when }
        return (StudyNotesSearch(model: self, byMeaning: false).hits(found.map(\.target), limit: limit), found.count)
    }
}
