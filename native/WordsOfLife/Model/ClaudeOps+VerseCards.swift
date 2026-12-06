import Foundation

/// `verseCards` (docs/claude-ops.md): the drawing box's More › Turn Pasted Verses into Cards for
/// Claude. The verse quotes on a handwritten note's pages become verse cards (VerseCards.swift),
/// or cards plain boxes again (`cards: false`), and `fold` folds or opens them all. Only the
/// boxes' flags change, never a stroke or a box's place. As every change to a page, it's a new
/// drawing and a new revision of the note (an accepted draft from Claude), so the page before
/// stays in the note's history; its questions move to the new drawing.
extension ClaudeOps {
    static let verseCardOpNames: Set<String> = ["verseCards"]

    func checkVerseCardOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "note", "drawing", "cards", "fold"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the verseCards op (note, drawing, cards, fold)") }
        guard let ref = op["note"] as? String, !ref.isEmpty else { throw Problem.message("“note” is required: the note's ID") }
        func flag(_ key: String) throws -> Bool? {
            guard let value = op[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw Problem.message("“\(key)” is true or false") }
            return number.boolValue
        }
        let cards = try flag("cards") ?? true
        let fold = try flag("fold")
        if !cards, fold == true { throw Problem.message("Plain boxes don't fold: leave out “fold” with “cards”: false") }

        let n = try note(ref, plan: plan)
        guard n.deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
        let ids = DrawingFormat.references(in: actions.body(n))
        guard !ids.isEmpty else { throw Problem.message("The note on \(n.anchor.reference) has no handwriting") }
        // Which pages: one named (its number from 1, or its ID), else all of them.
        var which = Array(1...ids.count)
        if let id = op["drawing"] as? String, Int(id) == nil, !id.isEmpty {
            guard let found = ids.firstIndex(where: { $0 == id || $0.hasPrefix(id) }) else { throw Problem.message("No drawing “\(id)” in the note") }
            which = [found + 1]
        } else if let value = op["drawing"] {
            guard let number = (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init), (1...ids.count).contains(number) else {
                throw Problem.message("“drawing”: the note has \(ids.count) drawing\(ids.count == 1 ? "" : "s") (1 for the first)")
            }
            which = [number]
        }
        func changed(_ texts: [DrawingData.Text]) -> [DrawingData.Text] {
            var out = VerseCards.carding(texts, on: cards)
            if let fold { out = out.map { t in var t = t; if t.card { t.folded = fold }; return t } }
            return out
        }
        // What would change now (an earlier op in this file may change a page again; the run
        // works from the page as it is then).
        var quotes = 0, touched = 0
        for w in which {
            guard let page = actions.drawing(ids[w - 1]) else { throw Problem.message("Drawing \(w) of the note isn't on this Mac yet") }
            quotes += VerseCards.counts(page.texts).quotes
            if changed(page.texts) != page.texts { touched += 1 }
        }
        guard quotes > 0 else { throw Problem.message("No pasted verses on \(which.count == 1 ? "that page" : "the note's pages") (a verse with its reference under it, as Add to note puts one)") }
        let what = cards ? (fold == true ? "into folded cards" : fold == false ? "into open cards" : "into cards") : "back into plain text"
        guard touched > 0 else {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "The pasted verses are \(cards ? "cards" : "plain text") already"), run: nil)
        }
        let detail = "Turn the pasted verses on the note \(ref)'s handwriting \(what)"
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail)) {
            let note = try note(ref, plan: plan)
            var body = actions.body(note)
            let now = DrawingFormat.references(in: body)
            var made: [String: String] = ["note": note.uid]
            var replaced: [(old: String, new: String)] = []
            var count = 0
            for w in which {
                let target = plan.latest(ids[w - 1])
                guard now.indices.contains(w - 1), now[w - 1] == target, let current = actions.drawing(target) else {
                    throw Problem.message("The note's drawings changed since this file was checked")
                }
                let texts = changed(current.texts)
                guard texts != current.texts else { continue }
                count += zip(texts, current.texts).filter { $0 != $1 }.count
                var page = current
                page.texts = texts
                let saved = try actions.saveDrawing(page)
                body = DrawingFormat.replacing(target, with: saved.uid, in: body)
                replaced.append((target, saved.uid))
                made["drawing\(w)"] = saved.uid
            }
            guard !replaced.isEmpty else { return Outcome(index: index, op: name, status: "skip", detail: "Nothing to change on the pages now") }
            let revisionNow = actions.current(note)
            let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "note-edit")
            draft.noteUID = note.uid
            draft.baseRevision = revisionNow?.uid
            draft.body = body
            draft.sourcesJSON = String(data: (try? JSONEncoder().encode(sources)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
            draft.author = author
            draft.modelName = modelName
            draft.request = request
            model.context.insert(draft)
            let revision = try actions.accept(draft, reviewed: revisionNow?.uid)
            for (old, new) in replaced {
                try actions.recordQuestions(nil, noteUID: note.uid, drawing: new, replacing: old)
                plan.replacedDrawings[old] = new
            }
            plan.touch(note.anchor)
            made["revision"] = revision.uid
            return Outcome(index: index, op: name, status: "did",
                           detail: "Turned \(count) pasted verse\(count == 1 ? "" : "s") on the note on \(note.anchor.reference) \(what)"
                               + " (no stroke moved; the pages before stay in the note's history)", made: made)
        }
    }
}
