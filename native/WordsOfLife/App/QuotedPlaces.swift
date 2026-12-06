import Foundation

extension AppModel {
    func quotedPlaces(of note: Note) -> [PassageRef] {
        let body = lookup().words[note.uid]?.body ?? ""
        return NoteMentions.suggestions(in: body + drawingWords(in: body), books: books.map { ($0.name, $0.chapters) }).filter { ref in
            guard let target = try? StudyActions.anchor(in: library, passage: ref) else { return true }
            return !note.anchor.sameWords(target) && !attachments(of: note.uid).contains { $0.anchor.sameWords(target) }
        }
    }

    func attachQuotedPlace(_ note: Note, _ ref: PassageRef) {
        do { _ = attachNote(note, to: try StudyActions.anchor(in: library, passage: ref)) }
        catch { report(error) }
    }
}
