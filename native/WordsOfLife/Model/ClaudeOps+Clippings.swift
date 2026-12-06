import Foundation

extension ClaudeOps {
    static let clippingsOpNames: Set<String> = ["clipping", "clippings"]

    func checkClippingsOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = name == "clippings"
            ? ["op", "uid", "action", "title", "introduction", "rank"]
            : ["op", "uid", "action", "collection", "excerpt", "source", "comment", "base", "preserveBranch", "rank"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the \(name) op") }
        func text(_ key: String, required: Bool = false) throws -> String? {
            guard let value = op[key] else {
                if required { throw Problem.message("“\(key)” is required") }; return nil
            }
            guard let value = value as? String, !required || !value.isEmpty else { throw Problem.message("“\(key)” must be text") }
            return value
        }
        let uid = try text("uid", required: true)!
        let action = try text("action") ?? "add"
        guard ["add", "edit", "move", "rank", "trash", "restore"].contains(action),
              name != "clippings" || action != "move" else { throw Problem.message("Unknown clippings action") }
        var rank: Double?
        if let value = op["rank"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
                throw Problem.message("“rank” must be a finite number")
            }; rank = number.doubleValue
        }
        if action == "rank", rank == nil { throw Problem.message("A rank action needs “rank”") }
        // One action per target avoids preflighting an unseen version. Related creations may use
        // an explicit collection UID created earlier in this file.
        let targetUID = name == "clipping" ? try actions.clipping(uid)?.uid ?? uid : uid
        guard plan.aliases.insert("clippings-target/\(name)/\(targetUID)").inserted else {
            throw Problem.message("Use each clipping or collection once per ops file")
        }
        func step(_ detail: String, madeUID: String? = nil, _ body: @escaping () throws -> Void) -> Step {
            let outcome = Outcome(index: index, op: name, status: "did", detail: detail, made: [name: madeUID ?? targetUID])
            return Step(outcome: outcome, run: { try body(); return outcome })
        }
        if name == "clippings" {
            let title = try text("title"), intro = try text("introduction")
            if let title { _ = try Clippings.title(title) }; if let intro { try Clippings.writing(intro) }
            let c = try actions.clippingCollection(uid)
            if action == "add" {
                guard c == nil, let title else { throw Problem.message("A new collection needs a new UID and title") }
                plan.studies.insert("clippings-live/" + uid)
                return step("Make the clippings collection “\(title)”") {
                    _ = try actions.makeClippingCollection(uid: uid, title: title, introduction: intro ?? "", rank: rank ?? 0)
                }
            }
            guard let c, c.deletedAt == nil || action == "restore" else { throw Problem.message("Restore or name an existing collection") }
            if action == "trash" { plan.studies.insert("clippings-removed/" + uid) }
            if action == "restore" { plan.studies.insert("clippings-live/" + uid) }
            return step("\(action.capitalized) the clippings collection “\(c.title)”") {
                try actions.changeClippingCollection(c, title: title, introduction: intro, rank: rank,
                    removed: action == "trash" ? true : action == "restore" ? false : nil)
            }
        }
        let collection = try text("collection"), comment = try text("comment")
        let base = op["base"] is NSNull ? nil : try text("base")
        var preserveBranch = false
        if let value = op["preserveBranch"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID(), action == "edit", comment != nil else { throw Problem.message("“preserveBranch” is a boolean for an explicit comment edit") }
            preserveBranch = number.boolValue
        }
        if let comment { try Clippings.writing(comment) }
        func live(_ collection: String) throws -> Bool {
            if plan.studies.contains("clippings-removed/" + collection) { return false }
            if plan.studies.contains("clippings-live/" + collection) { return true }
            return try actions.clippingCollection(collection).map { $0.deletedAt == nil } == true
        }
        if action == "add" {
            guard try actions.clipping(uid) == nil, let collection, try live(collection),
                  let excerpt = try text("excerpt", required: true), !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let raw = op["source"] as? [String: Any] else { throw Problem.message("A new clipping needs a new UID, live collection, excerpt and source") }
            try Clippings.writing(excerpt)
            let source = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: raw)).checked()
            let captured = try Clipping(uid: uid, collectionUID: collection, rank: rank ?? 0,
                excerpt: excerpt.trimmingCharacters(in: .whitespacesAndNewlines), source: source)
            if captured.uid != targetUID {
                guard plan.aliases.insert("clippings-target/clipping/" + captured.uid).inserted else {
                    throw Problem.message("Use each clipping once per ops file")
                }
            }
            return step("Keep a clipping from “\(source.title)”", madeUID: captured.uid) {
                _ = try actions.keepClipping(uid: uid, collection: collection, excerpt: excerpt, source: source, comment: comment ?? "", rank: rank)
            }
        }
        guard let card = try actions.clipping(uid), card.deletedAt == nil || action == "restore" else {
            throw Problem.message("Restore or name an existing clipping")
        }
        if action == "move", collection == nil { throw Problem.message("A move needs the destination collection UID") }
        guard try live(collection ?? card.collectionUID) || (action == "trash" && collection == nil && comment == nil && rank == nil) else {
            throw Problem.message("Choose or restore a live collection")
        }
        if let _ = comment {
            let heads = try actions.clippingCommentHeads(uid)
            let versions = try Clippings.resolve(actions.context).comments
            let knownBase = base == nil || versions.contains { $0.uid == base && $0.clippingUID == card.uid }
            guard (heads.isEmpty ? base == nil : heads.contains(where: { $0.uid == base })) || (preserveBranch && knownBase) else {
                throw Problem.message("Read the comment and supply its current head ID as “base”")
            }
        }
        guard op["excerpt"] == nil, op["source"] == nil else { throw Problem.message("An existing clipping's excerpt and source stay as captured; add another clipping for different words") }
        let title = card.source?.title ?? "its source"
        return step("\(action.capitalized) the clipping from “\(title)”") {
            try actions.changeClipping(card, collection: collection, rank: rank,
                removed: action == "trash" ? true : action == "restore" ? false : nil, comment: comment, base: base, preserveCommentBranch: preserveBranch)
        }
    }
}
