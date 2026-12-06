import Foundation

extension ClaudeOps {
    struct MeaningOpValue: Equatable {
        var uid: String
        var name: String
        var color: String
        var style: String
        var order: Double
        var removed: Bool
        init(uid: String, name: String, color: String, style: String, order: Double, removed: Bool) {
            self.uid = uid; self.name = name; self.color = color; self.style = style; self.order = order; self.removed = removed
        }
        init(_ row: MeaningVersion) {
            self.init(uid: row.meaningUID, name: row.name, color: row.color, style: row.style, order: row.order, removed: row.removed)
        }
    }
    func meaningValue(_ reference: String, plan: Plan) throws -> MeaningOpValue {
        let alias = reference.hasPrefix("@") ? String(reference.dropFirst()) : reference
        let reference = plan.meaningAliases[alias] ?? reference
        let current = actions.meanings(includingRemoved: true).map(MeaningOpValue.init)
        let values = Dictionary((current + Array(plan.meaningValues.values)).map { ($0.uid, $0) }, uniquingKeysWith: { _, b in b })
        if let exact = values[reference] { return exact }
        let folded = NoteFilter.fold(reference)
        let oldIDs = Set(actions.meaningVersions().filter { NoteFilter.fold($0.name) == folded }.map(\.meaningUID))
        let matches = values.values.filter { NoteFilter.fold($0.name) == folded || oldIDs.contains($0.uid) }
        guard matches.count == 1, let match = matches.first else { throw Problem.message("Meaning “\(reference)” is missing or ambiguous; use its identity UID") }
        return match
    }
}
