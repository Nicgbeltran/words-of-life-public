import Foundation

// Claude's ops on the books a person added (lane own-books; docs/claude-ops.md › Books you added).
// Every change goes through StudyActions (OwnBooks+Actions.swift) on every copy of the book, and
// nothing is deleted for good: a book goes to Trash and comes back with its notes. There is no op
// that adds a book: Claude adds books to the library with scripts/add_book.py.
//
//   {"op": "ownBook", "action": "rename", "book": "own-…", "title": "…", "author": "…"}
//   {"op": "ownBook", "action": "trash" | "restore", "book": "own-…"}
extension ClaudeOps {
    static let ownBookOpNames: Set<String> = ["ownBook"]

    func checkOwnBookOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func did(_ detail: String, _ made: [String: String] = [:]) -> Outcome { Outcome(index: index, op: name, status: "did", detail: detail, made: made) }
        func step(_ detail: String, _ run: @escaping () throws -> Outcome) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: run)
        }
        func skip(_ detail: String) -> Step { Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail), run: nil) }

        let action = (op["action"] as? String) ?? ""
        guard ["rename", "trash", "restore"].contains(action) else { throw Problem.message("ownBook's action is rename, trash or restore") }
        guard var uid = op["book"] as? String, !uid.isEmpty else { throw Problem.message("Give the book (“book”: its id, own-…)") }
        if uid.hasPrefix("book:") { uid = String(uid.dropFirst(5)) }
        let copies = actions.ownBookCopies(uid)
        guard OwnBooks.isOwn(uid), let shown = OwnBooks.current(copies) else { throw Problem.message("No book you added has the id \(uid)") }
        let trashed = OwnBooks.isTrashed(copies)
        switch action {
        case "rename":
            guard let title = (op["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), (1...300).contains(title.count) else {
                throw Problem.message("A book's title is 1 to 300 characters (“title”)")
            }
            let author = (op["author"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if title == shown.title && (author == nil || author == shown.author) { return skip("The book is called that already") }
            return step("Rename \(shown.title) to \(title)") {
                try self.actions.renameOwnBook(uid, title: title, author: author)
                self.model.refreshOwnBooksIndex()
                return did("Renamed the book \(title)", ["book": uid])
            }
        case "trash":
            if trashed { return skip("\(shown.title) is in Trash already") }
            return step("Move \(shown.title) to Trash") {
                try self.actions.trashOwnBook(uid)
                self.model.refreshOwnBooksIndex()
                return did("Moved \(shown.title) to Trash", ["book": uid])
            }
        default:
            if !trashed { return skip("\(shown.title) isn't in Trash") }
            return step("Restore \(shown.title)") {
                try self.actions.restoreOwnBook(uid)
                self.model.refreshOwnBooksIndex()
                return did("Restored \(shown.title)", ["book": uid])
            }
        }
    }
}
