import Foundation

/// Full non-destructive Discourse Arcing ops for Claude (Wave 6 Design 2, Decision 214, docs/claude-ops.md):
/// - `createDiscourseArc`: creates a phrasing/arcing diagram for a passage up to 40 verses (seeded from NASB95 + MACULA).
/// - `indentDiscourseArcProposition`: sets indentation (0...6) for a clause line.
/// - `splitDiscourseArcProposition`: atomically splits a clause & remaps all relation endpoints.
/// - `mergeDiscourseArcPropositions`: atomically merges adjacent clauses & remaps all relation endpoints.
/// - `addDiscourseArcRelation`: adds a logical arc (Ground, Inference, Purpose, Contrast…) with explicit main-point direction.
/// - `updateDiscourseArcRelation`: updates an existing live relation's kind, main-point direction, or note.
/// - `removeDiscourseArcRelation` / `restoreDiscourseArcRelation`: tombstone-only soft removal & recovery.
/// Simulates full `[ArcProposition]` and `[ArcRelation]` state sequentially during dry-run so
/// validation matches execution 1-for-1 and nothing is ever deleted for good.
extension ClaudeOps {
    static let discourseArcOpNames: Set<String> = [
        "createDiscourseArc",
        "indentDiscourseArcProposition",
        "splitDiscourseArcProposition",
        "mergeDiscourseArcPropositions",
        "addDiscourseArcRelation",
        "updateDiscourseArcRelation",
        "removeDiscourseArcRelation",
        "restoreDiscourseArcRelation",
    ]

    func checkDiscourseArcOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        switch name {
        case "createDiscourseArc": return try checkCreateDiscourseArc(index, name, op, plan)
        case "indentDiscourseArcProposition": return try checkIndentDiscourseArcProposition(index, name, op, plan)
        case "splitDiscourseArcProposition": return try checkSplitDiscourseArcProposition(index, name, op, plan)
        case "mergeDiscourseArcPropositions": return try checkMergeDiscourseArcPropositions(index, name, op, plan)
        case "addDiscourseArcRelation": return try checkAddDiscourseArcRelation(index, name, op, plan)
        case "updateDiscourseArcRelation": return try checkUpdateDiscourseArcRelation(index, name, op, plan)
        case "removeDiscourseArcRelation": return try checkRemoveOrRestoreDiscourseArcRelation(index, name, op, plan, restore: false)
        case "restoreDiscourseArcRelation": return try checkRemoveOrRestoreDiscourseArcRelation(index, name, op, plan, restore: true)
        default: throw Problem.message("Unknown discourse arc op “\(name)”")
        }
    }

    /// Resolves a board/arc reference consistently in BOTH dry-run planning and execution:
    /// planned aliases first, then planned lowercased titles, then existing live DB arcs.
    private func plannedArcKey(_ ref: String, plan: Plan) -> String? {
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let mapped = plan.arcAliasToPlanKey[trimmed] { return mapped }
        if let mapped = plan.arcTitleToPlanKey[trimmed.lowercased()] { return mapped }
        if let existing = actions.discourseArcs().first(where: { $0.uid == trimmed || $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing.uid
        }
        return nil
    }

    private func resolveArc(_ ref: String, plan: Plan) -> DiscourseArc? {
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mapped = plan.madeArcs[trimmed], let found = actions.discourseArc(mapped) { return found }
        if let mapped = plan.madeArcs[trimmed.lowercased()], let found = actions.discourseArc(mapped) { return found }
        return actions.discourseArcs().first { $0.uid == trimmed || $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private func ensureArcLoaded(_ key: String, plan: Plan) {
        guard !plan.arcPlannedLoaded.contains(key) else { return }
        plan.arcPlannedLoaded.insert(key)
        if !key.hasPrefix("planned:"), let arc = actions.discourseArc(key) {
            plan.arcPlannedProps[key] = actions.arcPropositions(arc)
            plan.arcPlannedRels[key] = actions.arcRelations(arc, includeDeleted: true)
        }
    }

    private func checkCreateDiscourseArc(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "book", "chapter", "start", "end", "title", "as"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in createDiscourseArc (book, chapter, start, end, title, as)")
        }
        guard let book = (op["book"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !book.isEmpty,
              let chapter = (op["chapter"] as? NSNumber)?.intValue, chapter > 0,
              let start = (op["start"] as? NSNumber)?.intValue, start > 0 else {
            throw Problem.message("createDiscourseArc requires book, chapter, and start verse")
        }
        let end = max(start, (op["end"] as? NSNumber)?.intValue ?? start)
        let span = end - start + 1
        guard span <= DiscourseArcs.maxVerseSpan else {
            throw Problem.message("createDiscourseArc supports up to \(DiscourseArcs.maxVerseSpan) verses per diagram (requested \(span))")
        }
        guard let loadedChapter = model.library.chapter(book, chapter) else {
            throw Problem.message("\(book) \(chapter) isn’t loaded on this device")
        }
        let maxVerse = loadedChapter.verses.map(\.number).max() ?? 0
        guard start <= maxVerse, end <= maxVerse else {
            throw Problem.message("\(book) \(chapter):\(start)–\(end) is out of range (chapter has \(maxVerse) verses)")
        }
        let verses = model.library.verses(book, chapter, start, end, span).map { ($0.verse, $0.text) }
        guard !verses.isEmpty else {
            throw Problem.message("\(book) \(chapter):\(start)–\(end) has no verses loaded")
        }
        let outline = model.syntax.outline(book: book, chapter: chapter, start: start, end: end)
        let seeded = DiscourseArcs.seedPropositions(verses: verses, syntaxOutline: outline)
        guard seeded.count <= DiscourseArcs.maxPropositions else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxPropositions) propositions")
        }

        let defaultTitle = start == end ? "\(book) \(chapter):\(start)" : "\(book) \(chapter):\(start)–\(end)"
        let title = ((op["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? defaultTitle
        let alias = (op["as"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let alias, !alias.isEmpty {
            guard plan.arcAliasToPlanKey[alias] == nil else {
                throw Problem.message("Duplicate discourse arc alias “\(alias)” in batch")
            }
        }
        let lower = title.lowercased()
        let planKey = "planned:\(lower)#\(index)"
        plan.arcTitles.insert(lower)
        if let alias, !alias.isEmpty {
            plan.arcAliases.insert(alias)
            plan.arcAliasToPlanKey[alias] = planKey
        }
        plan.arcTitleToPlanKey[lower] = planKey
        plan.arcPlannedLoaded.insert(planKey)
        plan.arcPlannedProps[planKey] = seeded
        plan.arcPlannedRels[planKey] = []

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Create discourse arc “\(title)”")) {
            let arc = try actions.createDiscourseArc(
                book: book, chapter: chapter, startVerse: start, endVerse: end, title: title, propositions: seeded
            )
            if let alias, !alias.isEmpty { plan.madeArcs[alias] = arc.uid }
            plan.madeArcs[lower] = arc.uid
            return Outcome(index: index, op: name, status: "did", detail: "Created discourse arc “\(arc.title)”", made: ["arc": arc.uid])
        }
    }

    private func checkIndentDiscourseArcProposition(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "arc", "index", "indent"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in indentDiscourseArcProposition (arc, index, indent)")
        }
        guard let arcRef = op["arc"] as? String, let arcKey = plannedArcKey(arcRef, plan: plan),
              let propIdx = (op["index"] as? NSNumber)?.intValue,
              let indent = (op["indent"] as? NSNumber)?.intValue, (0...6).contains(indent) else {
            throw Problem.message("indentDiscourseArcProposition requires arc, valid proposition index, and indent 0...6")
        }
        ensureArcLoaded(arcKey, plan: plan)
        var props = plan.arcPlannedProps[arcKey] ?? []
        guard props.indices.contains(propIdx) else {
            throw Problem.message("Proposition index \(propIdx) out of bounds (arc has \(props.count) propositions)")
        }
        props[propIdx].indent = indent
        plan.arcPlannedProps[arcKey] = props
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Indent proposition #\(propIdx) on “\(arcRef)”")) {
            guard let arc = resolveArc(arcRef, plan: plan) else { throw Problem.message("Discourse arc “\(arcRef)” not found") }
            try actions.indentDiscourseArcProposition(arc, index: propIdx, indent: indent)
            return Outcome(index: index, op: name, status: "did", detail: "Indented proposition #\(propIdx) to \(indent)", made: ["arc": arc.uid])
        }
    }

    private func checkSplitDiscourseArcProposition(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "arc", "index", "atWord"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in splitDiscourseArcProposition (arc, index, atWord)")
        }
        guard let arcRef = op["arc"] as? String, let arcKey = plannedArcKey(arcRef, plan: plan),
              let propIdx = (op["index"] as? NSNumber)?.intValue else {
            throw Problem.message("splitDiscourseArcProposition requires arc and proposition index")
        }
        let atWord = (op["atWord"] as? NSNumber)?.intValue
        ensureArcLoaded(arcKey, plan: plan)
        let props = plan.arcPlannedProps[arcKey] ?? []
        let rels = plan.arcPlannedRels[arcKey] ?? []
        guard props.indices.contains(propIdx) else {
            throw Problem.message("Proposition index \(propIdx) out of bounds (arc has \(props.count) propositions)")
        }
        guard props.count < DiscourseArcs.maxPropositions else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxPropositions) propositions")
        }
        guard let sim = DiscourseArcs.splitProposition(at: propIdx, atWord: atWord, propositions: props, relations: rels) else {
            throw Problem.message("Proposition #\(propIdx) needs at least two words to split")
        }
        plan.arcPlannedProps[arcKey] = sim.propositions
        plan.arcPlannedRels[arcKey] = sim.relations
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Split proposition #\(propIdx) on “\(arcRef)”")) {
            guard let arc = resolveArc(arcRef, plan: plan) else { throw Problem.message("Discourse arc “\(arcRef)” not found") }
            try actions.splitDiscourseArcProposition(arc, index: propIdx, atWord: atWord)
            return Outcome(index: index, op: name, status: "did", detail: "Split proposition #\(propIdx) on “\(arc.title)”", made: ["arc": arc.uid])
        }
    }

    private func checkMergeDiscourseArcPropositions(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "arc", "index"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in mergeDiscourseArcPropositions (arc, index)")
        }
        guard let arcRef = op["arc"] as? String, let arcKey = plannedArcKey(arcRef, plan: plan),
              let propIdx = (op["index"] as? NSNumber)?.intValue else {
            throw Problem.message("mergeDiscourseArcPropositions requires arc and proposition index")
        }
        ensureArcLoaded(arcKey, plan: plan)
        let props = plan.arcPlannedProps[arcKey] ?? []
        let rels = plan.arcPlannedRels[arcKey] ?? []
        guard let sim = DiscourseArcs.mergeProposition(at: propIdx, propositions: props, relations: rels) else {
            throw Problem.message("Need proposition #\(propIdx) and #\(propIdx + 1) to merge (arc has \(props.count) propositions)")
        }
        plan.arcPlannedProps[arcKey] = sim.propositions
        plan.arcPlannedRels[arcKey] = sim.relations
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Merge propositions #\(propIdx)–#\(propIdx + 1) on “\(arcRef)”")) {
            guard let arc = resolveArc(arcRef, plan: plan) else { throw Problem.message("Discourse arc “\(arcRef)” not found") }
            try actions.mergeDiscourseArcPropositions(arc, index: propIdx)
            return Outcome(index: index, op: name, status: "did", detail: "Merged propositions on “\(arc.title)”", made: ["arc": arc.uid])
        }
    }

    private func checkAddDiscourseArcRelation(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "arc", "from", "to", "kind", "main", "note", "as"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in addDiscourseArcRelation (arc, from, to, kind, main, note, as)")
        }
        guard let arcRef = op["arc"] as? String, let arcKey = plannedArcKey(arcRef, plan: plan),
              let fromIdx = (op["from"] as? NSNumber)?.intValue, fromIdx >= 0,
              let toIdx = (op["to"] as? NSNumber)?.intValue, toIdx >= 0, fromIdx != toIdx,
              let kindRaw = op["kind"] as? String, let kind = ArcRelationKind(rawValue: kindRaw) else {
            throw Problem.message("addDiscourseArcRelation requires arc, distinct from/to proposition indexes, and a valid ArcRelationKind")
        }
        let mainSide: ArcRelation.MainSide
        if let rawMain = op["main"] {
            guard let str = rawMain as? String, let parsed = ArcRelation.MainSide(rawValue: str) else {
                throw Problem.message("“main” must be first, second, or equal")
            }
            mainSide = kind.isCoordinate ? .equal : parsed
        } else {
            mainSide = kind.isCoordinate ? .equal : .first
        }

        ensureArcLoaded(arcKey, plan: plan)
        let props = plan.arcPlannedProps[arcKey] ?? []
        let lo = min(fromIdx, toIdx), hi = max(fromIdx, toIdx)
        guard props.indices.contains(lo), props.indices.contains(hi) else {
            throw Problem.message("Proposition index out of bounds (arc has \(props.count) propositions)")
        }
        var rels = plan.arcPlannedRels[arcKey] ?? []
        guard rels.filter({ $0.deletedAt == nil }).count < DiscourseArcs.maxRelations else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxRelations) live logical arcs")
        }

        let note = (op["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.count <= 2000 else { throw Problem.message("Keep an arc note to 2,000 characters") }
        let alias = (op["as"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let alias, !alias.isEmpty, plan.arcRelationAliasToID[alias] != nil {
            throw Problem.message("Duplicate relation alias “\(alias)” in batch")
        }
        let simRelID = "planned-rel-\(index)"
        let simRel = ArcRelation(
            id: simRelID,
            fromIndex: lo,
            toIndex: hi,
            fromPropID: props[lo].id,
            toPropID: props[hi].id,
            kind: kind,
            mainSide: mainSide,
            note: note
        )
        rels.append(simRel)
        plan.arcPlannedRels[arcKey] = rels
        if let alias, !alias.isEmpty { plan.arcRelationAliasToID[alias] = simRelID }

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Add \(kind.code) arc on “\(arcRef)”")) {
            guard let arc = resolveArc(arcRef, plan: plan) else {
                throw Problem.message("Discourse arc “\(arcRef)” not found")
            }
            let rel = try actions.addDiscourseArcRelation(arc, fromIndex: fromIdx, toIndex: toIdx, kind: kind, mainSide: mainSide, note: note)
            if let alias, !alias.isEmpty { plan.madeArcRelations[alias] = rel.id }
            return Outcome(index: index, op: name, status: "did", detail: "Added \(kind.title) arc on “\(arc.title)”",
                           made: ["arc": arc.uid, "relation": rel.id])
        }
    }

    private func checkUpdateDiscourseArcRelation(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "arc", "relation", "kind", "main", "note"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in updateDiscourseArcRelation (arc, relation, kind, main, note)")
        }
        guard let arcRef = op["arc"] as? String, let arcKey = plannedArcKey(arcRef, plan: plan),
              let relRef = op["relation"] as? String, !relRef.isEmpty else {
            throw Problem.message("updateDiscourseArcRelation requires arc and relation ID or alias")
        }
        ensureArcLoaded(arcKey, plan: plan)
        let relID = plan.arcRelationAliasToID[relRef] ?? relRef
        var rels = plan.arcPlannedRels[arcKey] ?? []
        guard let rIdx = rels.firstIndex(where: { $0.id == relID && $0.deletedAt == nil }) else {
            throw Problem.message("No live relation “\(relRef)” on discourse arc “\(arcRef)”")
        }
        let kind: ArcRelationKind?
        if let rawKind = op["kind"] {
            guard let kindStr = rawKind as? String, let k = ArcRelationKind(rawValue: kindStr) else {
                throw Problem.message("Unknown ArcRelationKind")
            }
            kind = k
        } else {
            kind = nil
        }
        let mainSide: ArcRelation.MainSide?
        if let rawMain = op["main"] {
            guard let mainStr = rawMain as? String, let m = ArcRelation.MainSide(rawValue: mainStr) else {
                throw Problem.message("“main” must be first, second, or equal")
            }
            mainSide = m
        } else {
            mainSide = nil
        }
        let note = op["note"] as? String
        if let note, note.trimmingCharacters(in: .whitespacesAndNewlines).count > 2000 {
            throw Problem.message("Keep an arc note to 2,000 characters")
        }
        if let kind { rels[rIdx].kind = kind }
        if let mainSide { rels[rIdx].mainSide = rels[rIdx].kind.isCoordinate ? .equal : mainSide }
        if let note { rels[rIdx].note = note.trimmingCharacters(in: .whitespacesAndNewlines) }
        plan.arcPlannedRels[arcKey] = rels

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Update relation “\(relRef)” on “\(arcRef)”")) {
            guard let arc = resolveArc(arcRef, plan: plan) else { throw Problem.message("Discourse arc “\(arcRef)” not found") }
            let rid = plan.madeArcRelations[relRef] ?? relRef
            try actions.updateDiscourseArcRelation(arc, relationID: rid, kind: kind, mainSide: mainSide, note: note)
            return Outcome(index: index, op: name, status: "did", detail: "Updated relation on “\(arc.title)”",
                           made: ["arc": arc.uid, "relation": rid])
        }
    }

    private func checkRemoveOrRestoreDiscourseArcRelation(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan, restore: Bool) throws -> Step {
        let allowed: Set<String> = ["op", "arc", "relation"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in \(name) (arc, relation)")
        }
        guard let arcRef = op["arc"] as? String, let arcKey = plannedArcKey(arcRef, plan: plan),
              let relRef = op["relation"] as? String, !relRef.isEmpty else {
            throw Problem.message("\(name) requires arc and relation ID or alias")
        }
        ensureArcLoaded(arcKey, plan: plan)
        let relID = plan.arcRelationAliasToID[relRef] ?? relRef
        let props = plan.arcPlannedProps[arcKey] ?? []
        var rels = plan.arcPlannedRels[arcKey] ?? []
        guard let rIdx = rels.firstIndex(where: { $0.id == relID }) else {
            throw Problem.message("No relation “\(relRef)” on discourse arc “\(arcRef)”")
        }
        let isLive = rels[rIdx].deletedAt == nil
        if restore && isLive {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "Relation is already live"), run: nil)
        }
        if !restore && !isLive {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "Relation is already removed"), run: nil)
        }
        if restore {
            guard rels[rIdx].resolvedEndpoints(in: props) != nil else {
                throw Problem.message("Relation “\(relRef)” cannot be restored because its clauses were merged together")
            }
            guard rels.filter({ $0.deletedAt == nil }).count < DiscourseArcs.maxRelations else {
                throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxRelations) live logical arcs")
            }
            rels[rIdx].deletedAt = nil
        } else {
            rels[rIdx].deletedAt = .now
        }
        plan.arcPlannedRels[arcKey] = rels

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restore" : "Remove") relation on “\(arcRef)”")) {
            guard let arc = resolveArc(arcRef, plan: plan) else { throw Problem.message("Discourse arc “\(arcRef)” not found") }
            let rid = plan.madeArcRelations[relRef] ?? relRef
            if restore {
                try actions.restoreDiscourseArcRelation(arc, relationID: rid)
            } else {
                try actions.removeDiscourseArcRelation(arc, relationID: rid)
            }
            return Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restored" : "Removed") relation on “\(arc.title)”",
                           made: ["arc": arc.uid, "relation": rid])
        }
    }
}
