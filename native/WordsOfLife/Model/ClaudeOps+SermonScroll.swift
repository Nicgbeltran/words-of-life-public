import Foundation

extension ClaudeOps {
    func checkSermonScrollOp(_ index: Int, _ op: [String: Any], _ plan: Plan) throws -> Step? {
        let keys = ["drop", "removeDrop", "restoreDrop"].filter { op[$0] != nil }
        guard !keys.isEmpty else { return nil }
        guard keys.count == 1, Set(op.keys).isSubset(of: ["op", "sermon", "drop", "removeDrop", "restoreDrop"]),
              let ref = op["sermon"] as? String, let value = op[keys[0]] as? String else {
            throw Problem.message("Give a sermon and exactly one of drop, removeDrop or restoreDrop")
        }
        try checkSermon(ref, plan: plan)
        let passage: PassageRef?, anchor: Anchor?
        if keys[0] == "drop" {
            let p = try self.passage(value), chapter = try self.chapter(p.book, p.chapter)
            let start = p.verse ?? 1, end = p.endChapter != nil || p.verse == nil ? chapter.verses.last?.number ?? start : p.endVerse ?? start
            passage = p; anchor = try StudyActions.anchor(in: chapter, start: start, end: end)
        } else { passage = nil; anchor = nil }
        let outcome = Outcome(index: index, op: "sermon", status: "did", detail: "Change the sermon's scroll")
        return Step(outcome: outcome, run: {
            let sermon = try self.sermon(ref, plan: plan)
            try actions.requireHistoryNow()
            if let passage, let anchor {
                let drop = try actions.dropInSermon(sermon, passage: passage, anchor: anchor)
                return Outcome(index: index, op: "sermon", status: "did", detail: "Printed another occurrence of \(passage.formatted)", made: ["sermon": sermon.uid, "drop": drop.uid])
            }
            if keys[0] == "removeDrop" {
                guard let drop = actions.sermonPieces(sermon.uid).first(where: { $0.uid == value && $0.placeKind == "scroll" }) else { throw Problem.message("That drop is not in this sermon") }
                try actions.removeSermonDrop(drop)
            } else {
                guard let removal = actions.writingChanges(place: sermon.uid).first(where: { $0.uid == value && $0.isRemoval }) else { throw Problem.message("Give this sermon's removal ID") }
                _ = try actions.restoreElements(undoing: removal.uid, place: sermon.uid)
            }
            return outcome
        })
    }
}
