import Foundation

// Claude's ops for the open note as a layer (NoteLayer.swift; docs/claude-ops.md): `highlight`
// takes an optional `note` (in ClaudeOps.swift), and `titleFromWords` names a note after words of
// the Bible, underlining them in blue as its title, or starts a note so titled.
extension ClaudeOps {
    static let noteLayerOpNames: Set<String> = ["titleFromWords"]

    /// A note named by ID, ID prefix or "@name" that is (or will be) live.
    func checkLiveNote(_ ref: String, plan: Plan) throws {
        if ref.hasPrefix("@") {
            guard plan.aliases.contains(String(ref.dropFirst())) else { throw Problem.message("“\(ref)” isn't a note made earlier in this file") }
            return
        }
        guard try note(ref, plan: plan).deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
    }

    /// The mark went into this note already, and the note shows at its words (nil: no note asked for).
    func alreadyInto(_ ref: String?, mark: Mark, plan: Plan) -> Bool {
        guard let ref else { return true }
        guard !ref.hasPrefix("@"), let into = try? note(ref, plan: plan) else { return false }
        return mark.noteUID == into.uid && actions.noteShows(into, at: mark.anchor)
    }

    func checkNoteLayerOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let place = try anchor(op)
        let title = StudyActions.titleFromWords(place.quote)
        guard !title.isEmpty else { throw Problem.message("Give the words to make the title (“words”)") }
        let noteRef = (op["note"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        if let noteRef { try checkLiveNote(noteRef, plan: plan) }
        let alias = (op["as"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let alias {
            guard noteRef == nil else { throw Problem.message("“as” names a new note; give it without “note”") }
            guard !plan.aliases.contains(alias) else { throw Problem.message("“as”: “\(alias)” names another note in this file") }
            plan.aliases.insert(alias)
        }
        if let noteRef, !noteRef.hasPrefix("@"), let found = try? note(noteRef, plan: plan), found.title == title,
           actions.marks(on: place).contains(where: { $0.noteUID == found.uid && $0.role == "title" }) {
            var outcome = Outcome(index: index, op: name, status: "skip", detail: "The note is called “\(title)” already, with those words underlined")
            outcome.made = ["note": found.uid]
            return Step(outcome: outcome, run: nil)
        }
        let detail = noteRef.map { "Name the note \($0) “\(title)” from \(place.reference)" } ?? "Start a note titled “\(title)” on \(place.reference)"
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: {
            if let noteRef {
                let into = try note(noteRef, plan: plan)
                let mark = try actions.title(into, from: place)
                plan.touch(place)
                return Outcome(index: index, op: name, status: "did",
                               detail: "Named the note on \(into.anchor.reference) “\(into.title)”, the words underlined in blue as its title",
                               made: ["note": into.uid, "highlight": mark.uid])
            }
            let made = try actions.newTitledNote(on: place)
            if let alias { plan.made[alias] = made.note.uid }
            plan.touch(place)
            return Outcome(index: index, op: name, status: "did",
                           detail: "Started the note “\(made.note.title)” on \(place.reference), the words underlined in blue as its title",
                           made: ["note": made.note.uid, "highlight": made.mark.uid])
        })
    }
}
