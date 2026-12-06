import Foundation

extension ClaudeOps {
    static let noteAttachmentOpNames: Set<String> = ["attach", "detach", "restoreAttachment"]

    func checkNoteAttachmentOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func text(_ key: String) throws -> String {
            guard let value = op[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Problem.message("Give \(key) as nonempty text")
            }
            return value
        }
        if name == "attach" {
            let ref = try text("note")
            if ref.hasPrefix("@") {
                guard plan.aliases.contains(String(ref.dropFirst())) else { throw Problem.message("No note made earlier as \(ref)") }
            } else {
                guard try note(ref, plan: plan).deletedAt == nil else { throw Problem.message("Restore the note first") }
            }
            let targets = ["passage", "book", "sermon"].filter { op[$0] != nil }
            guard targets.count == 1 else { throw Problem.message("Give one destination: passage, book with page, or sermon") }
            let place: Anchor
            var label = ""
            if op["sermon"] != nil {
                // Never a journal day (lane journal): a note isn't attached to a day as to a sermon.
                try refuseJournalDay(text("sermon"))
                let sermon = try byID(actions.everySession().filter { !$0.isJournalDay }, text("sermon"), uid: \.uid, what: "sermon")
                guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
                place = SermonRecord.anchor(sermon.uid); label = sermon.displayTitle
            } else if op["book"] != nil {
                if op["words"] != nil { place = try bookAnchor(op) }
                else {
                    let (id, found) = try book(op)
                    guard let page = found else { throw Problem.message("Give the book page") }
                    let paragraph: Int
                    if let raw = op["paragraph"] {
                        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue) else {
                            throw Problem.message("paragraph must be a whole number")
                        }
                        paragraph = n.intValue
                    } else if id.kind == .otherBook, let pageName = op["page"] as? String, pageName.contains(":") {
                        let parts = pageName.components(separatedBy: ":")
                        guard parts.count == 2, let n = Int(parts[1].trimmingCharacters(in: .whitespaces)), n > 0 else {
                            throw Problem.message("Give a chapter and verse such as Tobit 3:5, or a page with paragraph")
                        }
                        paragraph = n
                    } else { paragraph = 1 }
                    place = try StudyActions.anchor(in: page.asChapter, start: paragraph, end: paragraph, resource: id.resource)
                }
                label = place.reference
            } else {
                place = try anchor(op)
            }
            try NoteAttachments.check(place)
            if !ref.hasPrefix("@") {
                let found = try note(ref, plan: plan)
                try actions.checkLegacyPlace(found, to: place)
                // A note already in the sermon is refused here too, so a dry run says so; one with a
                // row there already is still a skip (or a restore), as `attach` has it.
                if !actions.hasAttachmentRow(found, at: place) { try actions.checkNotInSermon(found, at: place) }
            }
            return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Attach the note to \(label.isEmpty ? place.reference : label)"), run: {
                let note = try note(ref, plan: plan)
                let existing = NoteAttachments.resolved(actions.fetch(NoteAttachment.self)).first {
                    $0.noteUID == note.uid && $0.deletedAt == nil && $0.anchor == place
                }
                // A note an earlier op in this file put in the sermon (or made there under an
                // alias) wasn't in it at the check: a skip, so the ops after it still run.
                if !actions.hasAttachmentRow(note, at: place), (try? actions.checkNotInSermon(note, at: place)) == nil {
                    return Outcome(index: index, op: name, status: "skip", detail: "The note is already in this sermon", made: ["note": note.uid])
                }
                let row = try actions.attach(note, to: place, label: label)
                plan.touch(place)
                return Outcome(index: index, op: name, status: existing == nil ? "did" : "skip", detail: "Attached to \(row.label)", made: ["note": note.uid, "attachment": row.uid])
            })
        }
        let row = try byID(actions.fetch(NoteAttachment.self), text("attachment"), uid: \.uid, what: "attachment")
        let restore = name == "restoreAttachment"
        guard let note = actions.note(row.noteUID), !restore || note.deletedAt == nil else { throw Problem.message("Restore the note first") }
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restore" : "Remove") attachment on \(row.label)"), run: {
            let current = NoteAttachments.resolved(actions.fetch(NoteAttachment.self).filter { $0.legacyPlace == row.legacyPlace }).first
            let changed = current.map { ($0.deletedAt != nil) == restore } ?? false
            if restore { try actions.restoreAttachment(row) } else { try actions.detach(row) }
            plan.touch(row.anchor)
            return Outcome(index: index, op: name, status: changed ? "did" : "skip", detail: "\(restore ? "Restored" : "Removed") attachment on \(row.label); the note is kept", made: ["attachment": row.uid, "note": row.noteUID])
        })
    }
}
