import Foundation

extension ClaudeOps {
    static let prayerJoinOpNames: Set<String> = ["prayerRoles", "prayerCapture", "prayerPassage", "prayerBoundary", "sharedReading"]

    /// These ops name exact saved parents and reviewed values. Preflight never inserts models;
    /// each StudyActions writer repeats the checks inside its single-save transaction.
    func checkPrayerJoinOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func text(_ key: String) throws -> String {
            guard let value = op[key] as? String, !value.isEmpty else { throw Problem.message("Give \(key) as nonempty text") }
            return value
        }
        func decode<T: Decodable>(_ key: String, _ type: T.Type) throws -> T {
            guard let raw = op[key], JSONSerialization.isValidJSONObject(raw) else { throw Problem.message("Give the reviewed \(key) object") }
            func passageDefaults(_ object: [String: Any]) -> [String: Any] {
                object.merging(["resource": StudyBible.id, "removed": false]) { supplied, _ in supplied }
            }
            var checked: Any = raw
            if let object = raw as? [String: Any] {
                if key == "passage" { checked = passageDefaults(object) }
                else if key == "value", name == "prayerBoundary" || name == "sharedReading" {
                    var value = object.merging(["removed": false]) { supplied, _ in supplied }
                    if name == "sharedReading", let passage = object["passage"] as? [String: Any] { value["passage"] = passageDefaults(passage) }
                    checked = value
                }
            }
            return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: checked))
        }
        func base() throws -> String? {
            guard let raw = op["base"] else { throw Problem.message("Give base (the observed version/value, or null for new writing)") }
            if raw is NSNull { return nil }
            guard let value = raw as? String, !value.isEmpty else { throw Problem.message("base must be a version UID or null") }
            return value
        }
        func observed() throws -> Set<String> {
            guard let values = op["observed"] as? [String], Set(values).count == values.count,
                  values.allSatisfy({ !$0.isEmpty }) else { throw Problem.message("Give the exact observed head UIDs") }
            return Set(values)
        }
        func resolving() throws -> Bool {
            guard let raw = op["resolving"] else { return false }
            guard let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw Problem.message("resolving must be true or false") }
            return n.boolValue
        }
        func reserve(_ target: String) throws {
            guard plan.prayerJoinTargets.insert(name + "/" + target).inserted else { throw Problem.message("Review each target once per ops file") }
        }
        func step(_ detail: String, _ mutation: @escaping () throws -> [String: String]) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: {
                Outcome(index: index, op: name, status: "did", detail: detail, made: try mutation())
            })
        }
        switch name {
        case "prayerRoles":
            let uid = try text("prayer"), roles = try decode("roles", Prayers.Roles.self)
            guard op["base"] != nil else { throw Problem.message("Give the observed base roles or null for an unjoined prayer") }
            let baseline: Prayers.Roles? = op["base"] is NSNull ? nil : try decode("base", Prayers.Roles.self)
            let alternatives: Set<Prayers.Roles>? = op["resolving"] == nil ? nil : Set(try decode("resolving", [Prayers.Roles].self))
            _ = try actions.reviewPrayerRoles(uid, roles: roles, from: baseline, resolving: alternatives)
            try reserve(uid)
            return step("Save the reviewed prayer roles without changing words or rotation") {
                try actions.setPrayerRoles(uid, roles: roles, from: baseline, resolving: alternatives); return ["prayer": uid]
            }
        case "prayerCapture":
            let uid = try text("uid"), request = try prayerRequest(op)
            let passage = try decode("passage", PrayerSchema.Passage.self)
            guard passage == (try StudyActions.validatedPrayerPassage(passage.reference, library: model.library)) else { throw Problem.message("Review the current \(StudyBible.id) capture passage") }
            try actions.checkPrayerReads()
            guard actions.prayer(uid, includeRemoved: true) == nil, actions.questionFlag(uid) == nil,
                  try actions.prayerRead(PrayerDetails.self).allSatisfy({ $0.uid != uid }),
                  try actions.prayerRead(PrayerRevision.self).allSatisfy({ $0.prayerUID != uid }) else { throw Problem.message("This capture ID is already saved; open it to edit") }
            try reserve(uid)
            return step("Capture a prayer and its exact passage together") {
                try actions.prayerTransaction {
                    guard passage == (try StudyActions.validatedPrayerPassage(passage.reference, library: model.library)) else { throw Problem.message("The capture source changed; review it again") }
                    return ["prayer": try actions.capturePrayer(request, passage: passage.reference, library: model.library, uid: uid).uid]
                }
            }
        case "prayerPassage":
            let uid = try text("prayer"), passage = try decode("passage", PrayerSchema.Passage.self)
            let baseline = try base(), seen = try observed(), resolve = try resolving()
            try actions.reviewPrayerPassage(uid, passage, library: model.library, baseUID: baseline, observed: seen, resolving: resolve)
            try reserve(uid + "/" + passage.reference.formatted)
            return step("Save the reviewed passage reference and retain its earlier source") {
                let row = try actions.prayerTransaction {
                    try actions.reviewPrayerPassage(uid, passage, library: model.library, baseUID: baseline, observed: seen, resolving: resolve)
                    if let baseline { return try actions.refreshPrayerPassage(uid, passage, library: model.library, baseUID: baseline, observed: seen, resolving: resolve) }
                    return try actions.attachStructuredPrayerPassage(uid, passage, library: model.library)
                }
                return ["attachment": row.targetUID, "version": row.uid]
            }
        case "prayerBoundary":
            let target = try text("target"), value = try decode("value", PrayerSchema.Boundary.self)
            let baseline = try base(), seen = try observed(), resolve = try resolving()
            let parent: String? = op["parent"] == nil || op["parent"] is NSNull ? nil : try text("parent")
            try actions.reviewPrayerBoundary(targetUID: target, value: value, observed: seen, baseUID: baseline, resolving: resolve)
            if let parent {
                try actions.checkPrayerReads()
                guard let item = actions.prayer(parent), !item.isRemoved else { throw Problem.message("Choose the boundary's live parent prayer") }
            }
            try reserve(target)
            return step("Save one independently scoped boundary statement") {
                let row = try actions.saveReviewedPrayerBoundary(targetUID: target, value: value, observed: seen,
                                                                 baseUID: baseline, resolving: resolve, parentUID: parent)
                return ["statement": row.targetUID, "version": row.uid]
            }
        case "sharedReading":
            let value = try decode("value", PrayerSchema.SharedReading.self), baseline = try base(), seen = try observed(), resolve = try resolving()
            _ = try actions.reviewSharedReading(value, library: model.library, baseUID: baseline, observed: seen, resolving: resolve)
            try reserve(value.agreementUID)
            return step("Save shared study writing; People retains agreements and meetings") {
                let row = try actions.saveReviewedSharedReading(value, library: model.library, baseUID: baseline, observed: seen, resolving: resolve)
                return ["agreement": row.targetUID, "version": row.uid]
            }
        default: throw Problem.message("Unknown prayer join op")
        }
    }
}
