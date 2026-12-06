import Foundation

extension ClaudeOps {
    func checkHistoryOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "note", "revision", "highlight", "version", "writing", "moment", "restore"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in bringBack") }
        func text(_ key: String) -> String? { (op[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func resolve(_ asked: String, _ ids: [String], _ label: String) throws -> String {
            let ids = Array(Set(ids))
            if ids.contains(asked) { return asked }
            let found = ids.filter { asked.count >= 6 && $0.hasPrefix(asked) }
            guard found.count == 1 else { throw Problem.message("Give one exact \(label) ID, or a unique prefix of at least six characters") }
            return found[0]
        }
        for key in ["note", "revision", "highlight", "version", "writing", "moment"] where op[key] != nil {
            guard text(key) != nil else { throw Problem.message("bringBack \(key) must be a nonempty ID") }
        }
        if op["restore"] != nil && op["restore"] as? Bool == nil { throw Problem.message("bringBack restore must be true or false") }
        let targets = [text("note"), text("highlight"), text("writing")].compactMap { $0 }
        guard targets.count == 1 else { throw Problem.message("bringBack names one note, highlight or writing place") }
        let receipt = id + "/bring-back/" + String(index)
        let signature = String(decoding: try JSONSerialization.data(withJSONObject: op, options: [.sortedKeys]), as: UTF8.self)
        if let prior = actions.fetch(HistoryEvent.self).first(where: { $0.kind == "history-op" && $0.itemUID == receipt }) {
            guard prior.detail == signature else { throw Problem.message("This request ID already brought back a different version") }
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "This Bring Back request already ran"), run: nil)
        }
        let target: HistoryTarget, version: String
        if let asked = text("note") {
            guard op["moment"] == nil, op["restore"] == nil, !(text("revision") != nil && text("version") != nil) else { throw Problem.message("Note Bring Back takes one revision only") }
            let uid = try resolve(asked, actions.fetch(Note.self).map(\.uid), "note")
            guard actions.note(uid)?.deletedAt == nil else { throw Problem.message("Restore this note from Trash first") }
            guard let askedVersion = text("revision") ?? text("version") else { throw Problem.message("bringBack note needs revision") }
            target = .init(kind: "note", item: uid)
            version = try resolve(askedVersion, actions.revisions(of: uid).map(\.uid), "revision of this note")
        } else if let asked = text("highlight") {
            let uid = try resolve(asked, actions.allMarkRows().map(\.uid) + actions.orphanMarks().map { $0.snapshot.uid }, "highlight")
            guard text("note") == nil, text("writing") == nil, text("revision") == nil, text("moment") == nil else { throw Problem.message("Highlight Bring Back takes a version only") }
            let versions = actions.markVersions(of: uid)
            target = .init(kind: "highlight", item: uid)
            if op["restore"] as? Bool == true {
                guard text("version") == nil else { throw Problem.message("Choose either restore or one highlight version") }
                guard actions.markRow(uid) == nil || actions.markRow(uid)?.removedAt != nil else {
                    return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "That highlight is already shown"), run: nil)
                }
                guard let head = MarkVersions.heads(versions).first else { throw Problem.message("This highlight's versions have not arrived") }
                version = head.uid
            } else {
                guard let askedVersion = text("version") else { throw Problem.message("bringBack highlight needs version") }
                version = try resolve(askedVersion, versions.map(\.uid), "version of this highlight")
            }
        } else {
            guard op["revision"] == nil, op["version"] == nil, op["restore"] == nil else { throw Problem.message("Place Bring Back takes a moment only") }
            let data = actions.historySnapshot()
            let uid = try resolve(text("writing")!, data.places.map(\.id), "place")
            let moments = History.placeMoments(data, place: uid)
            target = .init(kind: "place", item: uid)
            if let askedMoment = text("moment") {
                version = try resolve(askedMoment, moments.map(\.id), "moment of this place")
            } else {
                let removals = StudyActions.newestRun(actions.standingRemovals(uid))
                guard let oldest = removals.last, let previous = moments.first(where: { ($0.at, $0.id) < (oldest.createdAt, oldest.uid) }) else {
                    return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "No earlier writing is missing"), run: nil)
                }
                version = previous.id
            }
            let moment = moments.first { $0.id == version }!
            if let why = actions.placeBringBackPlan(uid, moment: moment).0.refusal { throw Problem.message(why) }
        }
        if target.kind == "highlight" {
            guard let selected = actions.markVersions(of: target.item).first(where: { $0.uid == version }),
                  let snapshot = MarkVersions.resolved(selected, in: actions.fetch(MarkVersion.self)),
                  snapshot.meaningKnown || (op["restore"] as? Bool == true && actions.markRow(target.item) == nil) else {
                throw Problem.message("This highlight’s meaning has not arrived. Bring Back waits for its earlier versions.")
            }
            if let selected = actions.markVersions(of: target.item).first(where: { $0.uid == version }),
               let snapshot = MarkVersions.resolved(selected, in: actions.fetch(MarkVersion.self)) { plan.touch(snapshot.anchor) }
        }
        let detail = "Bring Back \(target.kind) \(target.item), version \(version)"
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: {
            guard model.historyReturnToNow(), model.drainPageWritingChecked() else { throw Problem.message("Keep pending writing before Bring Back") }
            var made = [target.kind: target.item, "from": version, "receipt": receipt]
            do {
                switch target.kind {
                case "note": made["revision"] = try actions.bringBackNote(target.item, version: version, saving: false).uid
                case "highlight": made["version"] = try actions.bringBackHighlight(target.item, version: version, restoringRemoved: op["restore"] as? Bool == true, saving: false).uid
                default:
                    guard let moment = History.placeMoments(actions.historySnapshot(), place: target.item).first(where: { $0.id == version }) else {
                        throw Problem.message("That earlier moment has not arrived")
                    }
                    made["group"] = try actions.bringBackPlace(target.item, moment: moment, saving: false)
                }
                actions.log("history-op", receipt, signature)
                try actions.saveHistory()
            } catch { actions.context.rollback(); throw error }
            model.changed()
            return Outcome(index: index, op: name, status: "did", detail: detail, made: made)
        })
    }
}
