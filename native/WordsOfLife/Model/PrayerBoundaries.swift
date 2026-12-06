import Foundation

/// Keep independent statement IDs in the existing version target, without new store fields.
/// Older request-scoped records used the request ID itself and remain readable.
enum PrayerBoundaryTarget {
    static func make(prayerUID: String?, statementUID: String = UUID().uuidString.lowercased()) -> String {
        if let prayerUID {
            return "boundary/request/" + statementUID + "/" + Data(prayerUID.utf8).base64EncodedString()
        }
        return "boundary/person/" + statementUID
    }
    static func prayerUID(_ target: String, personUID: String?) throws -> String? {
        if personUID != nil {
            guard !target.hasPrefix("boundary/request/") else { throw StudyActions.Problem.message("A boundary must have exactly one scope") }
            return nil
        }
        guard !target.hasPrefix("boundary/person/") else { throw StudyActions.Problem.message("A person boundary needs its person ID") }
        guard target.hasPrefix("boundary/request/") else { return target }
        let pieces = target.dropFirst("boundary/request/".count).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard pieces.count == 2, UUID(uuidString: String(pieces[0])) != nil,
              let bytes = Data(base64Encoded: String(pieces[1])), let uid = String(data: bytes, encoding: .utf8), !uid.isEmpty else {
            throw StudyActions.Problem.message("This boundary's request scope cannot be read")
        }
        return uid
    }
}

struct PrayerBoundarySnapshot: Identifiable, Equatable {
    var id: String
    var targetUID: String
    var value: PrayerSchema.Boundary
    var conflicted: Bool
    var prayerUID: String? { try? PrayerBoundaryTarget.prayerUID(targetUID, personUID: value.personUID) }

    func applies(prayerUID: String?, personUIDs: Set<String>, kind: String, on day: String) -> Bool {
        guard !value.removed, value.on <= day, value.expiresOn.map({ day <= $0 }) ?? true else { return false }
        let kinds = Set(value.kinds)
        let matchingKind = kinds.contains(kind) || (kind == "text-discussion" || kind == "invitation") && kinds.contains("contact")
        let person = value.personUID.flatMap(PrayerRoute.personUID)
        // A person statement follows only that person; its old target may also be a request ID.
        let matchingScope = person.map(personUIDs.contains) ?? (prayerUID != nil && prayerUID == self.prayerUID)
        return matchingKind && matchingScope
    }
}

extension StudyActions {
    func prayerBoundarySnapshots() throws -> [PrayerBoundarySnapshot] {
        var result: [PrayerBoundarySnapshot] = []
        for rows in Dictionary(grouping: try prayerVersions(PrayerDisclosureBoundary.self), by: \.targetUID).values {
            let heads = try Self.prayerVersionHeads(rows)
            for row in heads {
                try PrayerSchema.validate(PrayerDisclosureBoundary.self, row.payloadJSON)
                let value = try PrayerSchema.decode(PrayerSchema.Boundary.self, row.payloadJSON)
                _ = try PrayerBoundaryTarget.prayerUID(row.targetUID, personUID: value.personUID)
                if let end = value.expiresOn, end < value.on { throw Problem.message("A boundary's expiry precedes its statement day. Review it first.") }
                result.append(.init(id: row.uid, targetUID: row.targetUID, value: value, conflicted: heads.count > 1))
            }
        }
        return result.sorted { ($0.value.on, $0.id) > ($1.value.on, $1.id) }
    }

    /// The editor includes every statement inherited by a merge, including expired/removed
    /// versions. Each statement keeps its original request or person scope when amended.
    func editablePrayerBoundaries(prayerUID: String) throws -> [PrayerBoundarySnapshot] {
        try checkPrayerReads()
        let sources = try mergedPrayerUIDs(into: prayerUID)
        var people = Set<String>()
        for row in try prayerRead(PrayerDetails.self) where sources.contains(row.uid) {
            for uid in [Prayers.associationValue(row).personUID, Prayers.requesterValue(row).personUID].compactMap({ $0 }) {
                people.insert(try PrayerSchema.personUID(uid))
            }
        }
        return try prayerBoundarySnapshots().filter {
            $0.prayerUID.map(sources.contains) == true || $0.value.personUID.flatMap(PrayerRoute.personUID).map(people.contains) == true
        }
    }

    /// `readsChecked`: the caller ran `checkPrayerReads` for this state already (once per change for every
    /// prayer button on a page, AppModel.prayerUpdateSuggestionAllowed; lane speed-audit-3).
    func activePrayerBoundaries(prayerUID: String? = nil, personUIDs: [String] = [], kind: String, on day: String,
                                readsChecked: Bool = false) throws -> [PrayerBoundarySnapshot] {
        try Self.checkPrayerDay(day)
        guard ["sharing", "invitation", "text-discussion", "contact"].contains(kind) else { throw Problem.message("Choose a supported boundary action") }
        var people = Set(try personUIDs.map(PrayerSchema.personUID))
        let explicitContactTarget = !people.isEmpty && kind != "sharing"
        var sources = Set<String>()
        if let uid = prayerUID {
            if !readsChecked { try checkPrayerReads() }
            sources = try mergedPrayerUIDs(into: uid)
            for source in sources {
                guard let item = prayer(source, includeRemoved: true) else { throw Problem.message("This prayer's association is unavailable. Retry before contact or sharing.") }
                if let details = item.details {
                    for row in try prayerRead(PrayerDetails.self).filter({ $0.uid == source }) {
                        if !explicitContactTarget, let person = Prayers.associationValue(row).personUID { people.insert(try PrayerSchema.personUID(person)) }
                        if kind == "sharing", let requester = Prayers.requesterValue(row).personUID { people.insert(try PrayerSchema.personUID(requester)) }
                    }
                    if !explicitContactTarget, let person = details.personUID { people.insert(try PrayerSchema.personUID(person)) }
                    if kind == "sharing", let requester = details.requestedByUID { people.insert(try PrayerSchema.personUID(requester)) }
                } else if item.kind == .request { throw Problem.message("This prayer's associations are still arriving. Retry before contact or sharing.") }
            }
        }
        return try prayerBoundarySnapshots().filter { row in
            row.applies(prayerUID: row.prayerUID.flatMap { sources.contains($0) ? $0 : nil },
                        personUIDs: people, kind: kind, on: day)
        }
    }

    /// Override acknowledges the exact currently active statements, never future statements.
    func checkPrayerBoundaries(prayerUID: String? = nil, personUIDs: [String] = [], kind: String,
                               on day: String, overriding versions: Set<String> = []) throws {
        guard !context.hasChanges else { throw Problem.message("Save or cancel the pending study edit before contact or sharing") }
        let current = try activePrayerBoundaries(prayerUID: prayerUID, personUIDs: personUIDs, kind: kind, on: day)
        guard Set(current.map(\.id)).isSubset(of: versions) else {
            throw Problem.message("Review the active boundary statements and deliberately override them before continuing")
        }
    }

    /// An editor cannot erase a competing statement that arrived after its review.
    @discardableResult func saveReviewedPrayerBoundary(targetUID: String, value: PrayerSchema.Boundary,
                                                       observed: Set<String>, baseUID: String?, resolving: Bool = false,
                                                       parentUID: String? = nil) throws -> PrayerDisclosureBoundary {
        try requireHistoryNow()

        return try prayerTransaction {
            try reviewPrayerBoundary(targetUID: targetUID, value: value, observed: observed, baseUID: baseUID, resolving: resolving)
            if let uid = try PrayerBoundaryTarget.prayerUID(targetUID, personUID: value.personUID) ?? parentUID {
                try retainPrayerParent(uid)
            }
            var checked = value
            checked.personUID = try value.personUID.map(PrayerSchema.personUID)
            let row = try setPrayerBoundary(uid: targetUID, checked, from: baseUID)
            // The new record is still inside the outer transaction and has not been saved.
            if resolving { row.mergeUIDsJSON = try PrayerSchema.json(observed.sorted().filter { $0 != baseUID }) }
            return row
        }
    }

    /// Same read-only preflight for native editors and local ops; saving checks it again.
    func reviewPrayerBoundary(targetUID: String, value: PrayerSchema.Boundary, observed: Set<String>,
                              baseUID: String?, resolving: Bool = false) throws {
        try requireHistoryNow()

        try PrayerSchema.validate(PrayerDisclosureBoundary.self, PrayerSchema.json(value))
        try Self.checkPrayerDay(value.on)
        if let end = value.expiresOn { try Self.checkPrayerDay(end); guard end >= value.on else { throw Problem.message("Expiry must be on or after the statement day") } }
        let heads = try prayerVersionHeads(PrayerDisclosureBoundary.self, targetUID: targetUID)
        guard Set(heads.map(\.uid)) == observed else { throw Problem.message("These boundary statements changed. Review the new versions before saving.") }
        if heads.count > 1 && !resolving { throw Problem.message("Compare the boundary statements and choose to resolve the shown versions") }
        guard baseUID.map({ observed.contains($0) }) ?? heads.isEmpty else { throw Problem.message("Choose the boundary version you reviewed") }
        let scope = try PrayerBoundaryTarget.prayerUID(targetUID, personUID: value.personUID)
        for head in heads {
            let old = try PrayerSchema.decode(PrayerSchema.Boundary.self, head.payloadJSON)
            guard try old.personUID.map(PrayerSchema.personUID) == value.personUID.map(PrayerSchema.personUID),
                  try PrayerBoundaryTarget.prayerUID(targetUID, personUID: old.personUID) == scope else {
                throw Problem.message("Keep this statement's scope; add a separate statement for another person or request")
            }
        }
        if let scope { try checkPrayerReads(); guard let item = prayer(scope), !item.isRemoved else { throw Problem.message("Restore this prayer before saving its boundary") } }
    }
}
