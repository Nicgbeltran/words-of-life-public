import Foundation
import CryptoKit
import SwiftData

extension ClaudeOps {
    struct PrayerOpValue {
        var uid: String
        var kind: PrayerItem.Kind
        var request: Prayers.Request
        var state: String
        var answer: String
        var answeredOn: String?
        var removed: Bool
        var hasDetails: Bool
    }

    struct PrayerOpUpdateValue {
        var uid: String
        var prayerUID: String
        var on: String
        var text: String
        var removed: Bool
        var amendmentHeads: [String] = []
    }

    struct PrayerOpIndex {
        var values: [String: PrayerOpValue]
        var imports: [String: [PrayerImportItem]]
        var sources: [PrayerImportSource.Identity: [PrayerImportItem]]
        var updates: [String: [PrayerUpdate]]
        var updateAmendments: [String: [PrayerUpdateAmendment]]
        var revisions: [String: [PrayerRevision]]
        var events: [String: [PrayerEvent]]
        var logicalEvents: [String: Prayers.Event]
        var cancelledEvents: Set<String>
        var policy: Prayers.Settings
        var hands: [String: [PrayerHand]]
        var handCandidates: [String: [PrayerHand]]
        var corrections: Set<String>
    }

    private func indexPrayerOps(_ plan: Plan) throws {
        guard plan.prayerIndex == nil else { return }
        let receipts = actions.fetch(PrayerImportItem.self)
        let events = actions.fetch(PrayerEvent.self)
        let changes = try actions.prayerVersions(PrayerEventChange.self)
        let logicalEvents = try StudyActions.projectPrayerEvents(events, changes: changes)
        let changedKeys = Set(changes.map(\.targetUID))
        let hands = actions.fetch(PrayerHand.self)
        plan.prayerIndex = PrayerOpIndex(values: Dictionary(actions.prayers(includeRemoved: true).map { (item: PrayerItem) in (item.id, prayerValue(item)) }, uniquingKeysWith: { a, _ in a }),
            imports: Dictionary(grouping: receipts, by: { $0.recordUID }),
            sources: Dictionary(grouping: receipts, by: { PrayerImportSource(sourcePath: $0.sourcePath, fragmentKey: $0.fragmentKey, contentHash: $0.contentHash).identity }),
            updates: Dictionary(grouping: actions.fetch(PrayerUpdate.self), by: { $0.uid }),
            updateAmendments: Dictionary(grouping: try actions.prayerVersions(PrayerUpdateAmendment.self), by: { $0.targetUID }),
            revisions: Dictionary(grouping: actions.fetch(PrayerRevision.self), by: { $0.prayerUID }),
            events: Dictionary(grouping: events, by: { $0.uid }),
            logicalEvents: Dictionary(logicalEvents.map { (prayerEventKey($0.prayerUID, $0.personUID, $0.on), $0) }, uniquingKeysWith: { a, _ in a }),
            cancelledEvents: Set(logicalEvents.filter { !$0.isLive }.map { prayerEventKey($0.prayerUID, $0.personUID, $0.on) }).intersection(changedKeys),
            policy: actions.prayerSettings(),
            hands: Dictionary(grouping: hands, by: { $0.uid }),
            handCandidates: Dictionary(grouping: hands, by: { $0.candidateUID }),
            corrections: Set(actions.fetch(HistoryEvent.self, #Predicate { $0.kind == "prayed-corrected" }).map { $0.itemUID + "/" + $0.detail }))
    }

    private func importReceipts(_ uid: String, source: PrayerImportSource? = nil, plan: Plan) -> [PrayerImportItem] {
        if let index = plan.prayerIndex {
            let rows = (index.imports[uid] ?? []) + (source.flatMap { index.sources[$0.identity] } ?? [])
            return Array(Dictionary(rows.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { a, _ in a }).values)
        }
        if let source {
            let path = source.sourcePath, fragment = source.fragmentKey
            return actions.fetch(PrayerImportItem.self, #Predicate { $0.recordUID == uid || ($0.sourcePath == path && $0.fragmentKey == fragment) })
        }
        return actions.fetch(PrayerImportItem.self, #Predicate { $0.recordUID == uid })
    }

    private func updateCopies(_ uid: String, _ plan: Plan) -> [PrayerUpdate] {
        if let index = plan.prayerIndex { return index.updates[uid] ?? [] }
        return actions.fetch(PrayerUpdate.self, #Predicate { $0.uid == uid })
    }
    private func eventCopies(_ uid: String, _ plan: Plan) -> [PrayerEvent] {
        if let index = plan.prayerIndex { return index.events[uid] ?? [] }
        return actions.fetch(PrayerEvent.self, #Predicate { $0.uid == uid })
    }
    private func handCopies(_ uid: String, candidate: String, _ plan: Plan) -> [PrayerHand] {
        if let index = plan.prayerIndex { return (index.hands[uid] ?? []) + (index.handCandidates[candidate] ?? []) }
        return actions.fetch(PrayerHand.self, #Predicate { $0.uid == uid || $0.candidateUID == candidate })
    }

    private func revisionCopies(_ uid: String, _ plan: Plan) -> [PrayerRevision] {
        if let index = plan.prayerIndex { return index.revisions[uid] ?? [] }
        return actions.prayerRevisions(uid)
    }

    private func prayerEventKey(_ prayer: String?, _ person: String?, _ day: String) -> String {
        "\(prayer == nil ? "person" : "prayer")/\(prayer ?? person ?? "")/\(day)"
    }

    private func plannedPrayerEvent(_ prayer: String?, _ person: String?, _ day: String, _ plan: Plan) throws -> Prayers.Event? {
        let key = prayerEventKey(prayer, person, day)
        if let event = plan.prayerEventValues[key] { return event }
        if let index = plan.prayerIndex { return index.logicalEvents[key] }
        let rows = try actions.prayerRead(PrayerEvent.self, #Predicate { $0.prayerUID == prayer && $0.personUID == person && $0.on == day })
        let changes = try actions.prayerRead(PrayerEventChange.self, #Predicate { $0.targetUID == key })
        return try StudyActions.projectPrayerEvents(rows, changes: changes).first
    }

    private func plannedPrayerEventCancelled(_ key: String, _ plan: Plan) throws -> Bool {
        if let cancelled = plan.prayerEventCancellations[key] { return cancelled }
        if let index = plan.prayerIndex { return index.cancelledEvents.contains(key) }
        let rows = try actions.prayerRead(PrayerEventChange.self, #Predicate { $0.targetUID == key })
        return try StudyActions.prayerVersionHeads(rows).contains {
            try PrayerSchema.decode(PrayerSchema.EventStatus.self, $0.payloadJSON).cancelled
        }
    }

    func plannedPrayerUpdate(_ uid: String, _ plan: Plan) throws -> PrayerOpUpdateValue? {
        var value = plan.prayerUpdateValues[uid]
        if value == nil {
            let copies = updateCopies(uid, plan)
            guard let winner = copies.max(by: { ($0.updatedAt, $0.uid) < ($1.updatedAt, $1.uid) }),
                  copies.allSatisfy({ $0.prayerUID == winner.prayerUID && $0.on == winner.on && $0.text == winner.text }) else { return nil }
            value = PrayerOpUpdateValue(uid: uid, prayerUID: winner.prayerUID, on: winner.on, text: winner.text, removed: winner.removedAt != nil)
        }
        guard var projected = value else { return nil }
        let rows = try plannedUpdateAmendments(uid, plan)
        let replaced = Set(rows.compactMap(\.base)).union(rows.flatMap(\.merges))
        let heads = rows.filter { !replaced.contains($0.id) }.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
        if let head = heads.first {
            let current = try PrayerSchema.decode(PrayerSchema.Development.self, head.json)
            projected.on = current.on; projected.text = current.text; projected.removed = current.removed
        }
        projected.amendmentHeads = heads.map(\.id)
        return projected
    }

    private func plannedUpdateAmendments(_ uid: String, _ plan: Plan) throws -> [PrayerWU2OpVersion] {
        let key = String(describing: PrayerUpdateAmendment.self) + "/" + uid
        if let rows = plan.prayerWU2Versions[key] { return rows }
        let rows = try plan.prayerIndex.map { $0.updateAmendments[uid] ?? [] }
            ?? actions.prayerVersions(PrayerUpdateAmendment.self, targetUID: uid)
        return try rows.map { PrayerWU2OpVersion(id: $0.uid, base: $0.baseUID,
            merges: try PrayerSchema.decode([String].self, $0.mergeUIDsJSON), json: $0.payloadJSON, at: $0.createdAt) }
    }

    private func planUpdateAmendment(_ current: PrayerOpUpdateValue, value: PrayerSchema.Development,
                                     versionUID: String, plan: Plan) throws {
        let key = String(describing: PrayerUpdateAmendment.self) + "/" + current.uid
        var rows = try plannedUpdateAmendments(current.uid, plan)
        rows.append(PrayerWU2OpVersion(id: versionUID, base: current.amendmentHeads.first, merges: [],
                                      json: try PrayerSchema.json(value), at: .now))
        plan.prayerWU2Versions[key] = rows
        var next = current
        next.on = value.on; next.text = value.text; next.removed = value.removed; next.amendmentHeads = [versionUID]
        plan.prayerUpdateValues[current.uid] = next
    }

    static let prayerOpNames: Set<String> = Set(["prayer", "prayed", "prayerSettings", "importPrayer",
        "importPrayerUpdate", "importPrayerEvent", "importPrayerHand", "recordImportItem", "retryPrayerArchive", "acceptPrayerImport", "prayerEvent"]).union(prayerWU2OpNames)

    static func prayerJSON(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    static func prayerDigest(_ text: String) -> String {
        SHA256.hash(data: Data(text.precomposedStringWithCanonicalMapping.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func prayerIdentityValues(_ value: Any) -> Any {
        if let rows = value as? [Any] { return rows.map(prayerIdentityValues) }
        guard let row = value as? [String: Any] else { return value }
        let identities: Set<String> = ["sourcePath", "fragmentKey", "label", "title", "name", "personName",
                                       "personUID", "uid", "recordUID", "prayerUID", "candidateUID", "dealKey", "folder"]
        var normalized: [String: Any] = [:]
        for (key, value) in row {
            if identities.contains(key), let text = value as? String {
                normalized[key] = text.precomposedStringWithCanonicalMapping
            } else { normalized[key] = prayerIdentityValues(value) }
        }
        return normalized
    }

    private func prayerText(_ op: [String: Any], _ key: String, required: Bool = false) throws -> String? {
        guard let raw = op[key], !(raw is NSNull) else {
            if required { throw Problem.message("Give “\(key)” as text") }
            return nil
        }
        guard let value = raw as? String, !required || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.message("Give “\(key)” as text")
        }
        return value
    }

    private func prayerBool(_ op: [String: Any], _ key: String, default value: Bool) throws -> Bool {
        guard let raw = op[key] else { return value }
        guard let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            throw Problem.message("“\(key)” must be true or false")
        }
        return n.boolValue
    }

    private func prayerInt(_ op: [String: Any], _ key: String, default value: Int) throws -> Int {
        guard let raw = op[key] else { return value }
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue) else {
            throw Problem.message("“\(key)” must be a whole number")
        }
        return n.intValue
    }

    private func prayerDay(_ op: [String: Any], _ key: String, required: Bool = false) throws -> String? {
        let day = try prayerText(op, key, required: required)
        if let day { try StudyActions.checkPrayerDay(day) }
        return day
    }

    private func prayerSource(_ op: [String: Any], tracker: Bool = false) throws -> PrayerImportSource {
        guard let raw = tracker ? op : op["source"] as? [String: Any] else { throw Problem.message("Give import source provenance") }
        let path = try prayerText(raw, "sourcePath", required: true)!
        let fragment = try prayerText(raw, "fragmentKey", required: true)!
        let hash = try prayerText(raw, "contentHash", required: true)!
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains(".."), path.count <= 2000,
              fragment.count <= 1000, hash.count == 64, hash.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            throw Problem.message("Use a relative source path, structural fragment and lowercase SHA-256 hash")
        }
        if !tracker {
            var payload = op; payload.removeValue(forKey: "source")
            guard hash == Self.prayerDigest(try Self.prayerJSON(payload)) else { throw Problem.message("Import contentHash does not match its payload") }
        }
        return PrayerImportSource(sourcePath: path, fragmentKey: fragment, contentHash: hash)
    }

    func prayerRequest(_ op: [String: Any], current: Prayers.Request? = nil, importing: Bool = false) throws -> Prayers.Request {
        var value = current ?? Prayers.Request(title: "", body: "")
        let titleKey = importing ? "label" : "title"
        if let title = try prayerText(op, titleKey, required: current == nil) { value.title = title }
        if let body = try prayerText(op, "body", required: current == nil) { value.body = body }
        if let raw = op["subject"] {
            guard let subject = raw as? [String: Any] else { throw Problem.message("subject is {kind, personUID, personName}") }
            value.subjectKind = try prayerText(subject, "kind", required: true)!
            value.personUID = try prayerText(subject, "personUID")
            value.personName = try prayerText(subject, "personName") ?? ""
            if value.subjectKind == "person", value.personName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw Problem.message("Keep the person's name with their UID")
            }
        }
        if let requester = op["requestedBy"] as? [String: Any] {
            value.requestedByUID = try prayerText(requester, "personUID").map(PrayerSchema.personUID)
            value.requestedByName = try prayerText(requester, "personName") ?? ""
        }
        if let topic = try prayerText(op, "topicName") { value.topicName = topic }
        if let category = try prayerText(op, "category") { value.category = category }
        if let priority = try prayerText(op, "priority") { value.priority = priority }
        if op["prayOn"] != nil {
            if let on = try prayerText(op, "prayOn") {
                if on.count == 10 { value.prayOnKind = "date"; value.prayOnValue = on }
                else { value.prayOnKind = "weekday"; value.prayOnValue = on.lowercased() }
            } else { value.prayOnKind = "none"; value.prayOnValue = "" }
        }
        if op["created"] != nil { value.createdOn = try prayerDay(op, "created") }
        if let dealKey = try prayerText(op, "dealKey") { value.dealKey = dealKey }
        value.isMonument = try prayerBool(op, "isMonument", default: value.isMonument)
        value.dailyEnabled = try prayerBool(op, "dailyEnabled", default: value.dailyEnabled)
        return try actions.checkedPrayer(value)
    }

    private func prayerValue(_ item: PrayerItem) -> PrayerOpValue {
        let request = Prayers.request(for: item)
        return PrayerOpValue(uid: item.id, kind: item.kind, request: request,
                             state: PrayerWU2.state(item),
                             answer: item.answer, answeredOn: item.prayerAnsweredOn, removed: item.isRemoved, hasDetails: item.details != nil)
    }

    private func reviewedHandCopies(_ uid: String) -> [PrayerHand] {
        let prefix = uid + "/import/"
        return actions.fetch(PrayerHand.self, #Predicate { $0.uid == uid || $0.uid.starts(with: prefix) })
    }

    private func reviewedPrayerValue(_ current: PrayerOpValue, reviewed: Prayers.Request,
                                    payload: [String: Any], fields: [String]) -> PrayerOpValue {
        var value = current
        if fields.contains("body") { value.request.body = reviewed.body }
        if fields.contains("title") { value.request.title = reviewed.title }
        if fields.contains("subject") {
            value.request.subjectKind = reviewed.subjectKind
            value.request.personUID = reviewed.personUID; value.request.personName = reviewed.personName
        }
        if fields.contains("category") { value.request.category = reviewed.category }
        if fields.contains("priority") { value.request.priority = reviewed.priority }
        if fields.contains("prayOn"), payload["prayOn"] != nil {
            value.request.prayOnKind = reviewed.prayOnKind; value.request.prayOnValue = reviewed.prayOnValue
        }
        if fields.contains("created"), payload["created"] != nil { value.request.createdOn = reviewed.createdOn }
        if fields.contains("isMonument"), payload["isMonument"] != nil { value.request.isMonument = reviewed.isMonument }
        if fields.contains("dailyEnabled"), payload["dailyEnabled"] != nil { value.request.dailyEnabled = reviewed.dailyEnabled }
        if fields.contains("status") {
            value.state = payload["status"] as! String
            value.answeredOn = payload["answeredOn"] as? String
        }
        if fields.contains("answer"), payload["answer"] != nil { value.answer = payload["answer"] as? String ?? "" }
        if fields.contains("isMonument"), payload["isMonument"] != nil, value.request.isMonument { value.state = "answered" }
        return value
    }

    func plannedPrayer(_ ref: String, _ plan: Plan) throws -> PrayerOpValue {
        if let value = plan.prayerValues[ref] { return value }
        if let value = plan.prayerIndex?.values[ref] { plan.prayerValues[ref] = value; return value }
        if plan.prayerIndex == nil, let item = actions.reviewPrayer(ref, includeRemoved: true) {
            let value = prayerValue(item); plan.prayerValues[ref] = value; return value
        }
        if plan.prayerExactOnly { throw Problem.message("No prayer with that exact UID; refresh its dependencies") }
        let items = plan.prayerIndex.map { Array($0.values.values) } ?? actions.prayers(includeRemoved: true).map(prayerValue)
        let all = items.filter { plan.prayerValues[$0.uid] == nil } + Array(plan.prayerValues.values)
        let value = try byID(all, ref, uid: \.uid, what: "prayer")
        plan.prayerValues[value.uid] = value
        return value
    }

    func prayerReviewToken(for uid: String) throws -> String {
        let plan = Plan(); plan.prayerExactOnly = true
        return try prayerReviewToken(plannedPrayer(uid, plan))
    }

    func prayerReviewToken(_ value: PrayerOpValue) throws -> String {
        let r = value.request
        return Self.prayerDigest(try Self.prayerJSON(["title": r.title, "body": r.body,
            "subject": ["kind": r.subjectKind, "personUID": r.personUID as Any? ?? NSNull(), "personName": r.personName],
            "category": r.category, "priority": r.priority, "prayOnKind": r.prayOnKind, "prayOnValue": r.prayOnValue,
            "created": r.createdOn as Any? ?? NSNull(), "isMonument": r.isMonument, "dailyEnabled": r.dailyEnabled,
            "status": value.state, "answer": value.answer, "answeredOn": value.answeredOn as Any? ?? NSNull()]))
    }

    private func prayerParent(_ uid: String, _ plan: Plan) throws {
        if plan.assumedPrayerUIDs.contains(uid) { return }
        let parent = try plannedPrayer(uid, plan)
        guard parent.uid == uid, !parent.removed else { throw Problem.message("No live parent prayer with that exact UID") }
    }

    private func plannedImport(_ source: PrayerImportSource, uid: String, _ plan: Plan) throws -> Bool {
        let key = uid.precomposedStringWithCanonicalMapping
        guard plan.prayerSourceOwners[source.identity].map({ $0 == key }) ?? true else {
            throw Problem.message("This source fragment already belongs to another record")
        }
        let receipts = importReceipts(key, source: source, plan: plan)
        guard receipts.allSatisfy({ $0.recordUID == key && $0.fragmentKey == source.fragmentKey }) else {
            throw Problem.message("This source fragment belongs to another record")
        }
        let matching = receipts.filter { $0.contentHash == source.contentHash }
        guard receipts.isEmpty || !matching.isEmpty else {
            let base = PrayerImportSource.latestAccepted(receipts)?.lastImportedRevisionUID ?? "none"
            throw Problem.message("This import changed. Review it against imported revision \(base); existing writing and provenance stay intact")
        }
        guard Set(matching.compactMap(\.lastImportedRevisionUID)).count <= 1 else { throw Problem.message("Conflicting accepted imported bases need review") }
        plan.prayerSourceOwners[source.identity] = key
        let accepted = matching.first
        if accepted != nil { return true }
        if let prior = plan.prayerImports[key] {
            guard prior.contains(where: { $0.accepts(source) }) else {
                throw Problem.message("This batch changes an already accepted import fragment; review it first")
            }
            return true
        }
        return false
    }

    /// Checks use value plans, never temporary models. Just before each mutation, check again
    /// against saved records with no assumptions, protecting dependencies and immutable IDs.
    func checkPrayerOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan, recheck: Bool = true) throws -> Step {
        let op = Self.prayerIdentityValues(op) as! [String: Any]
        if recheck { try indexPrayerOps(plan) }
        else { plan.prayerExactOnly = true }
        if Self.prayerWU2OpNames.contains(name) { return try checkPrayerWU2Op(index, name, op, plan, recheck: recheck) }
        func outcome(_ status: String, _ detail: String, _ made: [String: String] = [:]) -> Outcome {
            Outcome(index: index, op: name, status: status, detail: detail, made: made)
        }
        func skip(_ detail: String) -> Step { Step(outcome: outcome("skip", detail), run: nil) }
        func step(_ detail: String, _ mutation: @escaping () throws -> [String: String]) -> Step {
            var exact = op
            // Prefixes are resolved once during batch preflight. At execution, a
            // missing exact record refuses instead of scanning the entire study.
            if ["prayer", "prayed", "prayerEvent"].contains(name), op["action"] as? String != "add" {
                for key in ["prayer", "prayerUID", "uid"] {
                    if let ref = op[key] as? String,
                       let value = try? byID(Array(plan.prayerValues.values), ref, uid: \.uid, what: "prayer") {
                        exact[key] = value.uid
                    }
                }
            }
            return Step(outcome: outcome("did", detail), run: {
                if recheck {
                    let fresh = try self.checkPrayerOp(index, name, exact, Plan(), recheck: false)
                    return try fresh.run?() ?? fresh.outcome
                }
                return outcome("did", detail, try mutation())
            })
        }
        switch name {
        case "retryPrayerArchive":
            return step("Retry the readable archive; saved study data stays intact") { [:] }
        case "acceptPrayerImport":
            guard let payload = op["payload"] as? [String: Any],
                  let kind = payload["op"] as? String,
                  ["importPrayer", "importPrayerUpdate", "importPrayerHand"].contains(kind) else {
                throw Problem.message("Choose a request, update or saved-hand revision payload for review")
            }
            let uid = try prayerText(payload, "uid", required: true)!
            let source = try prayerSource(payload)
            let previous = try prayerText(op, "previousHash", required: true)!
            let receipts = importReceipts(uid, source: source, plan: plan).filter { $0.recordUID == uid && $0.fragmentKey == source.fragmentKey }
            guard !importReceipts(uid, source: source, plan: plan).contains(where: { source.matches($0.sourcePath, $0.fragmentKey) && $0.recordUID != uid }) else {
                throw Problem.message("This source fragment belongs to another record")
            }
            if receipts.contains(where: { $0.contentHash == source.contentHash }) || plan.prayerImports[uid]?.contains(source) == true { return skip("This reviewed version is already accepted") }
            guard !receipts.isEmpty, Set(receipts.map(\.contentHash)).contains(previous),
                  PrayerImportSource.latestAccepted(receipts)?.contentHash == previous else {
                throw Problem.message("The accepted source changed after this review; refresh it before accepting")
            }
            let base = try prayerText(op, "base")
            let fields = op["fields"] as? [String] ?? ["body"]
            guard op["fields"] == nil || op["fields"] is [String] else { throw Problem.message("fields is a list of reviewed request fields") }
            let prior = receipts.filter { $0.contentHash == previous }
            if kind == "importPrayer" {
                guard source.fragmentKey == "request", let base,
                      Set(prior.compactMap(\.lastImportedRevisionUID)) == [base],
                      revisionCopies(uid, plan).contains(where: { $0.uid == base }) else {
                    throw Problem.message("Review against the exact accepted imported revision base")
                }
                _ = try prayerRequest(payload, importing: true)
                var value = try plannedPrayer(uid, plan)
                let reviewed = try prayerRequest(payload, current: value.request, importing: true)
                guard !value.removed else { throw Problem.message("Restore the prayer before accepting a changed source") }
                let allowed: Set<String> = ["body", "title", "subject", "category", "priority", "prayOn", "created", "isMonument", "dailyEnabled", "status", "answer"]
                guard !fields.isEmpty, Set(fields).isSubset(of: allowed), !fields.contains("dealKey") else { throw Problem.message("Choose the source fields being accepted") }
                if fields.contains(where: { $0 != "body" }) {
                    guard try prayerText(op, "expected") == prayerReviewToken(value) else { throw Problem.message("Local prayer details changed; refresh the review") }
                }
                guard let status = payload["status"] as? String, ["active", "resting", "answered"].contains(status) else { throw Problem.message("Invalid reviewed prayer status") }
                let on = try prayerDay(payload, "answeredOn")
                guard on == nil || status == "answered" else { throw Problem.message("An answer date needs answered status") }
                try actions.checkAnswer(text: prayerText(payload, "answer") ?? "", noteUID: nil)
                value = reviewedPrayerValue(value, reviewed: reviewed, payload: payload, fields: fields)
                plan.prayerValues[uid] = value
            } else if kind == "importPrayerUpdate" {
                let parent = try prayerText(payload, "prayerUID", required: true)!
                try prayerParent(parent, plan)
                let on = try prayerDay(payload, "on", required: true)!
                _ = try actions.checkedPrayerBody(prayerText(payload, "text", required: true)!)
                let prefix = uid + "/import/"
                let copies = actions.fetch(PrayerUpdate.self, #Predicate { $0.uid == uid || $0.uid.starts(with: prefix) })
                guard source.fragmentKey.hasPrefix("update/\(on)/"), copies.contains(where: { $0.prayerUID == parent && $0.on == on && $0.removedAt == nil }) else {
                    throw Problem.message("Review the original live update and retain its parent and day")
                }
            } else {
                let on = try prayerDay(payload, "on", required: true)!
                guard source.fragmentKey == "hand/\(on)", try prayerText(payload, "candidateUID") == "0/imported/" + uid,
                      try prayerText(payload, "sourceKind") == "imported", try prayerInt(payload, "algorithmVersion", default: 1) == 1,
                      reviewedHandCopies(uid).contains(where: { $0.on == on && $0.removedAt == nil }) else {
                    throw Problem.message("Review an existing live imported hand for the same day")
                }
                _ = try prayerHandPayload(payload, plan: plan)
            }
            plan.prayerImports[uid, default: []].append(source)
            return step("Accept the selected source changes and retain earlier provenance") {
                let hand = kind == "importPrayerHand" ? try prayerHandPayload(payload, plan: Plan()) : nil
                try actions.acceptReviewedPrayerImport(payload, source: source, previousHash: previous, baseUID: base,
                    fields: fields, author: author, hand: hand, reviewedRequest: kind == "importPrayer" ? try prayerRequest(payload, current: plannedPrayer(uid, Plan()).request, importing: true) : nil)
                return ["record": uid, "contentHash": source.contentHash, "importedBase": importReceipts(uid, plan: Plan()).first(where: { $0.contentHash == source.contentHash })?.lastImportedRevisionUID ?? ""]
            }
        case "prayerSettings":
            var policy = plan.prayerPolicy ?? plan.prayerIndex?.policy ?? actions.prayerSettings()
            let old = policy
            if let zone = try prayerText(op, "timeZoneID") { policy.timeZoneID = zone }
            policy.quota = try prayerInt(op, "quota", default: policy.quota)
            policy.perCategory = try prayerInt(op, "perCategory", default: policy.perCategory)
            guard TimeZone(identifier: policy.timeZoneID) != nil, (1...100).contains(policy.quota), (1...100).contains(policy.perCategory) else {
                throw Problem.message("Choose a time zone and prayer limits between 1 and 100")
            }
            plan.prayerPolicy = policy
            if old.timeZoneID == policy.timeZoneID && old.quota == policy.quota && old.perCategory == policy.perCategory && old.removedAt == nil && old.setupConfirmed {
                return skip("Prayer settings already so")
            }
            return step("Set shared prayer settings") {
                _ = try actions.setPrayerSettings(timeZoneID: policy.timeZoneID, quota: policy.quota, perCategory: policy.perCategory)
                return [:]
            }
        case "prayed":
            let day = try prayerDay(op, "on", required: true)!
            let ref = try prayerText(op, "prayer") ?? prayerText(op, "prayerUID")
            let person = try prayerText(op, "personUID").map(PrayerSchema.personUID)
            guard (ref == nil) != (person == nil), person.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? true else { throw Problem.message("Give one prayer or personUID") }
            var prayerUID: String?
            if let ref {
                let value = try plannedPrayer(ref, plan)
                guard !value.removed else { throw Problem.message("Restore the prayer first") }
                prayerUID = value.uid
            }
            let eventID = "\(prayerUID == nil ? "person" : "prayer")/\(prayerUID ?? person!)/\(day)"
            let existing = try plannedPrayerEvent(prayerUID, person, day, plan)
            guard try !plannedPrayerEventCancelled(eventID, plan) else {
                throw Problem.message("This prayed record was cancelled; explicitly restore it first")
            }
            if existing?.removedAt == nil && existing?.evidence == "tapped" { return skip("Already prayed on \(day)") }
            plan.prayerEventValues[eventID] = Prayers.Event(id: "prayed/\(prayerUID ?? ("person/" + person!))/\(day)", rank: existing?.rank ?? 0,
                prayerUID: prayerUID, personUID: person, on: day, evidence: "tapped", createdAt: existing?.createdAt ?? .now,
                updatedAt: .now, removedAt: nil)
            plan.prayerEvents.insert(eventID)
            return step("Record Prayed on \(day)") {
                let event = try actions.prayed(prayerUID: prayerUID, personUID: person, on: day)
                return ["event": event.uid]
            }
        case "prayerEvent":
            let action = try prayerText(op, "action", required: true)!
            guard ["remove", "restore", "correct"].contains(action) else { throw Problem.message("prayerEvent action is remove, restore or correct") }
            let on = try prayerDay(op, "on", required: true)!
            let ref = try prayerText(op, "prayer"), person = try prayerText(op, "personUID").map(PrayerSchema.personUID)
            guard (ref == nil) != (person == nil), person == nil || !person!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem.message("Choose one exact prayer or person target") }
            let uid = try ref.map { try plannedPrayer($0, plan).uid }
            let ident = "\(uid == nil ? "person" : "prayer")/\(uid ?? person!)/\(on)"
            guard var event = try plannedPrayerEvent(uid, person, on, plan) else { throw Problem.message("No recorded prayer for that target and day") }
            let to = action == "correct" ? try prayerDay(op, "to", required: true) : nil
            if to == on { return skip("The recorded prayer day is already so") }
            let next = action == "correct" ? "correct/\(ident)/\(to!)" : "\(action)/\(ident)"
            if let to {
                let correctionKey = event.id + "/" + to
                let saved = plan.prayerIndex?.corrections.contains(correctionKey) ?? actions.reviewedPrayerCorrection(event.id, to: to)
                if plan.prayerEvents.contains(next) || saved { return skip("This day correction was already accepted; restoration is explicit") }
                guard event.isLive else { throw Problem.message("Restore the recorded prayer before correcting its day") }
                if let target = try plannedPrayerEvent(uid, person, to, plan), !target.isLive {
                    throw Problem.message("Restore the destination prayer record explicitly before correcting to that day")
                }
            }
            if action != "correct", action == "restore" ? event.isLive : !event.isLive {
                return skip("Prayer record is already so")
            }
            plan.prayerEvents.insert(next)
            let originalEvent = event
            event.removedAt = action == "restore" ? nil : .now
            plan.prayerEventValues[ident] = event
            plan.prayerEventCancellations[ident] = action != "restore"
            if let to {
                var corrected = try plannedPrayerEvent(uid, person, to, plan) ?? originalEvent
                corrected.id = "prayed/\(uid ?? ("person/" + person!))/\(to)"; corrected.on = to; corrected.removedAt = nil
                if originalEvent.evidence == "tapped" { corrected.evidence = "tapped" }
                plan.prayerEventValues[prayerEventKey(uid, person, to)] = corrected
            }
            return step("\(action.capitalized) the recorded prayer; hand membership stays intact") {
                if let to { try actions.correctReviewedPrayerEvent(originalEvent, to: to) }
                else { try actions.removePrayerEvent(originalEvent, restore: action == "restore") }
                return ["event": "prayed/\(uid ?? ("person/" + person!))/\(to ?? on)"]
            }
        case "prayer":
            let action = try prayerText(op, "action", required: true)!
            if action == "add" {
                var request = try prayerRequest(op)
                let uid = try prayerText(op, "uid") ?? "prayer/" + Self.prayerDigest(try Self.prayerJSON(op))
                guard !uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem.message("Give a nonempty prayer UID") }
                if request.dealKey.isEmpty { request.dealKey = uid }
                if plan.prayerValues[uid] != nil || (plan.prayerIndex.map { $0.values[uid] != nil } ?? (actions.reviewPrayer(uid, includeRemoved: true) != nil)) {
                    return skip("Prayer already exists; add never restores or rewrites it")
                }
                guard actions.questionFlag(uid) == nil else { throw Problem.message("That ID belongs to another kind of mark") }
                plan.prayerValues[uid] = PrayerOpValue(uid: uid, kind: .request, request: request, state: request.isMonument ? "answered" : "active",
                                                      answer: "", removed: false, hasDetails: true)
                return step("Add prayer “\(request.title)”") { ["prayer": try actions.addPrayer(request, uid: uid, author: author).uid] }
            }
            let ref = try prayerText(op, "prayer") ?? prayerText(op, "uid", required: true)!
            var value = try plannedPrayer(ref, plan)
            guard !value.removed || ["restore", "remove", "removeUpdate", "restoreUpdate"].contains(action) else { throw Problem.message("Restore the prayer first") }
            let uid = value.uid
            switch action {
            case "remove", "restore":
                let restore = action == "restore"
                if value.removed != restore { return skip(restore ? "Prayer is already live" : "Prayer is already removed") }
                value.removed = !restore; plan.prayerValues[uid] = value
                return step(restore ? "Restore the prayer" : "Remove the prayer recoverably") {
                    guard let item = actions.reviewPrayer(uid, includeRemoved: true) else { throw Problem.message("Prayer is no longer here") }
                    try actions.removePrayer(item, restore: restore); return ["prayer": uid]
                }
            case "removeUpdate", "restoreUpdate", "editUpdate":
                let updateID = try prayerText(op, "update", required: true)!
                guard let current = try plannedPrayerUpdate(updateID, plan), current.prayerUID == uid else { throw Problem.message("Choose an update belonging to this prayer") }
                guard current.amendmentHeads.count <= 1 else { throw Problem.message("Compare and resolve the conflicting development versions before changing it") }
                if action == "editUpdate" {
                    let text = try actions.checkedPrayerBody(prayerText(op, "text", required: true)!)
                    let on = try prayerDay(op, "on") ?? current.on
                    let observedHash = try prayerText(op, "baseTextHash", required: true)!
                    let amendmentUID = "amend/" + updateID + "/" + Self.prayerDigest(observedHash + "\u{0}" + on + "\u{0}" + text)
                    let legacyUID = "amend/" + updateID + "/" + Self.prayerDigest(on + "\u{0}" + text)
                    if try plannedUpdateAmendments(updateID, plan).contains(where: { $0.id == amendmentUID })
                        || !updateCopies(legacyUID, plan).isEmpty { return skip("This reviewed update amendment is already saved") }
                    guard observedHash == Self.prayerDigest(current.on + "\u{0}" + current.text),
                          !current.removed else { throw Problem.message("The observed update changed or was removed; refresh it before editing") }
                    try planUpdateAmendment(current, value: .init(on: on, text: text), versionUID: amendmentUID, plan: plan)
                    return step("Amend the update, retaining earlier words recoverably") {
                        guard let saved = updateCopies(updateID, Plan()).first else { throw Problem.message("Observed update is no longer here") }
                        try actions.amendReviewedPrayerUpdate(saved, uid: amendmentUID, on: on, text: text, expectedHeads: current.amendmentHeads)
                        return ["update": updateID, "amendment": amendmentUID]
                    }
                }
                let restore = action == "restoreUpdate"
                if current.removed != restore { return skip("The update is already so") }
                try planUpdateAmendment(current, value: .init(on: current.on, text: current.text, removed: !restore),
                                        versionUID: UUID().uuidString.lowercased(), plan: plan)
                return step(restore ? "Restore the update" : "Remove the update recoverably") {
                    try actions.removeReviewedPrayerUpdate(updateID, prayerUID: uid, restore: restore, expectedHeads: current.amendmentHeads)
                    return ["update": updateID]
                }
            case "relink", "keepSeparate":
                if let current = actions.reviewPrayer(uid) {
                    if action == "keepSeparate" && current.kind == .request { return skip("Prayer is already separate") }
                    if action == "relink", let flag = current.flag, flag.kind == "typed",
                       let target = try prayerText(op, "to"), target == Questions.typedID(note: flag.noteUID, text: flag.label, purpose: .prayer) {
                        return skip("Prayer is already linked to this source")
                    }
                }
                guard let source = actions.reviewPrayer(uid), source.kind == .typed, source.sourceChanged, source.details != nil else { throw Problem.message("Choose a joined prayer whose source words changed") }
                if action == "keepSeparate" {
                    return step("Keep this prayer separate from its changed source") { try actions.keepPrayerSeparate(uid); return ["prayer": uid] }
                }
                let targetID = try prayerText(op, "to", required: true)!
                guard let target = actions.reviewPrayer(targetID), target.id != uid, target.kind == .typed, !target.sourceChanged, target.flag == nil, target.details == nil else { throw Problem.message("Choose an exact current unowned prayer source candidate") }
                return step("Relink the prayer to the explicitly reviewed source") {
                    try actions.relinkPrayer(uid, to: target); return ["prayer": uid]
                }
            case "edit":
                let request = try prayerRequest(op, current: value.request)
                guard value.hasDetails else { throw Problem.message("Attach this note prayer before editing its request words; editNote changes its source") }
                guard value.kind != .typed || request.title == value.request.title else {
                    throw Problem.message("A typed prayer's title is its source line; use editNote to change it")
                }
                let baseUID = try prayerText(op, "base")
                let revisions = revisionCopies(uid, plan)
                if let baseUID, !revisions.contains(where: { $0.uid == baseUID }) { throw Problem.message("That base revision belongs to another prayer or is missing") }
                let requestedMerges = op["resolving"] as? [String] ?? []
                if let raw = op["resolving"], !(raw is [String]) { throw Problem.message("resolving must be revision UID strings") }
                guard requestedMerges.allSatisfy({ id in revisions.contains { $0.uid == id } }) else { throw Problem.message("A merge revision is missing or belongs to another prayer") }
                let currentHeads = StudyActions.prayerHeads(among: revisions)
                let heads = Set(currentHeads.map(\.uid))
                let merges = requestedMerges.filter { heads.contains($0) }
                var comparison = request
                if actions.prayerEditAlreadySaved(uid, from: baseUID, body: request.body, resolving: requestedMerges) {
                    comparison.body = value.request.body
                }
                if comparison == value.request && merges.isEmpty { return skip("Prayer words and details already so") }
                guard baseUID != nil || currentHeads.count <= 1 else { throw Problem.message("Choose a base revision for this conflicted prayer") }
                guard request.body == value.request.body || baseUID != nil else { throw Problem.message("A body edit needs the observed base revision; read it before preparing the edit") }
                value.request = request
                if request.isMonument { value.state = "answered" }
                plan.prayerValues[uid] = value
                return step("Edit prayer “\(request.title)”") {
                    let item = try livePrayer(uid)
                    let flag = try actions.materializePrayer(item)
                    let base = baseUID.flatMap { id in actions.prayerRevisions(uid).first { $0.uid == id } }
                    try actions.editPrayerDetails(flag, request, from: base, resolving: merges, author: author)
                    return ["prayer": uid]
                }
            case "attach":
                let personUID = try prayerText(op, "personUID", required: true)!
                let personName = try prayerText(op, "personName", required: true)!
                var subject = value.request
                subject.subjectKind = "person"; subject.personUID = personUID; subject.personName = personName
                subject = try actions.checkedPrayer(subject)
                if value.hasDetails && subject.personUID == value.request.personUID && subject.personName == value.request.personName
                    && value.request.subjectKind == "person" && value.request.dailyEnabled { return skip("Prayer already attached to this person") }
                value.request = subject; value.request.dailyEnabled = true; value.hasDetails = true; plan.prayerValues[uid] = value
                return step("Attach prayer to \(subject.personName)") {
                    _ = try actions.addToDailyPrayers(livePrayer(uid), subjectKind: "person", personUID: subject.personUID, personName: subject.personName)
                    return ["prayer": uid]
                }
            case "update":
                let day = try prayerDay(op, "on", required: true)!
                let text = try actions.checkedPrayerBody(prayerText(op, "text", required: true)!)
                let updateUID = try prayerText(op, "updateUID") ?? "update/\(uid)/\(day)/" + Self.prayerDigest(text)
                let payload = try Self.prayerJSON(["prayer": uid, "on": day, "text": text])
                if let prior = plan.prayerUpdates[updateUID] {
                    guard prior == payload else { throw Problem.message("That update ID has different words or a different target/day") }
                    return skip("Update already saved")
                }
                let copies = updateCopies(updateUID, plan)
                guard copies.allSatisfy({ $0.prayerUID == uid && $0.on == day && $0.text == text }) else { throw Problem.message("That update ID has different words or a different target/day") }
                plan.prayerUpdates[updateUID] = payload
                plan.prayerUpdateValues[updateUID] = PrayerOpUpdateValue(uid: updateUID, prayerUID: uid, on: day, text: text, removed: copies.first?.removedAt != nil)
                if !copies.isEmpty { return skip("Update already saved (including removed updates)") }
                return step("Add prayer update on \(day)") {
                    ["update": try actions.updatePrayer(livePrayer(uid), on: day, text: text, uid: updateUID).uid]
                }
            case "answer":
                let answer = (try prayerText(op, "answer") ?? value.answer).trimmingCharacters(in: .whitespacesAndNewlines)
                try actions.checkAnswer(text: answer, noteUID: nil)
                let policy = plan.prayerPolicy ?? plan.prayerIndex?.policy ?? actions.prayerSettings()
                let day = op["on"] is NSNull ? nil : try prayerDay(op, "on") ?? (value.state == "answered" ? value.answeredOn : PrayerDealer.day(for: .now, timeZoneID: policy.timeZoneID)?.key)
                if value.state == "answered" && value.answer == answer && value.answeredOn == day { return skip("Prayer already answered") }
                plan.prayerStateTransitions.insert(uid)
                value.state = "answered"; value.answer = answer; value.answeredOn = day; plan.prayerValues[uid] = value
                return step("Answer prayer") {
                    _ = try actions.answer(livePrayer(uid), text: answer, on: .some(day), at: op["on"] is NSNull ? nil : .now)
                    return ["prayer": uid]
                }
            case "rest":
                guard ["active", "resting"].contains(value.state) else { throw Problem.message("Reopen this prayer before resting it") }
                let until = try prayerDay(op, "until")
                let savedResume = try actions.prayerState(uid)?.resumeOn
                if value.state == "resting", until == nil || savedResume == until { return skip("Prayer already resting") }
                plan.prayerStateTransitions.insert(uid)
                value.state = "resting"; plan.prayerValues[uid] = value
                return step("Rest prayer") {
                    if let until { try actions.restPrayer(livePrayer(uid), until: until) }
                    else { try actions.restPrayer(livePrayer(uid)) }
                    return ["prayer": uid]
                }
            case "reopen":
                if value.state == "active" { return skip("Prayer already active") }
                plan.prayerStateTransitions.insert(uid)
                value.state = "active"; value.answeredOn = nil; value.request.isMonument = false
                plan.prayerValues[uid] = value
                return step("Reopen prayer") { try actions.reopen(livePrayer(uid)); return ["prayer": uid] }
            default: throw Problem.message("prayer action is add, edit, update, answer, rest, reopen, attach, remove, restore, editUpdate, removeUpdate, restoreUpdate, relink or keepSeparate")
            }
        case "recordImportItem":
            let uid = try prayerText(op, "recordUID", required: true)!
            let source = try prayerSource(op, tracker: true)
            guard try plannedImport(source, uid: uid, plan) else {
                throw Problem.message("No accepted import with this hash; an assumed UID or current writing cannot repair provenance")
            }
            let key = uid.precomposedStringWithCanonicalMapping
            let saved = plan.prayerImports[key]?.contains(source) == true || importReceipts(key, source: source, plan: plan).contains {
                $0.recordUID.precomposedStringWithCanonicalMapping == key
                    && source == PrayerImportSource(sourcePath: $0.sourcePath, fragmentKey: $0.fragmentKey, contentHash: $0.contentHash)
            }
            if !saved { plan.prayerImports[key, default: []].append(source) }
            if saved { return skip("Accepted import provenance already saved atomically") }
            return step("Repair renamed source lookup from accepted provenance") {
                try actions.recordPrayerImportItem(source, recordUID: uid)
                return [:]
            }
        case "importPrayer", "importPrayerUpdate", "importPrayerEvent", "importPrayerHand":
            let uid = try prayerText(op, "uid", required: true)!
            let source = try prayerSource(op)
            if try plannedImport(source, uid: uid, plan) { return skip("Import already accepted; existing writing and removals stay intact") }
            switch name {
            case "importPrayer":
                let request = try prayerRequest(op, importing: true)
                let status = try prayerText(op, "status", required: true)!
                let day = try prayerDay(op, "answeredOn")
                let answer = try prayerText(op, "answer") ?? ""
                try actions.checkAnswer(text: answer, noteUID: nil)
                guard ["active", "resting", "answered"].contains(status), source.fragmentKey == "request",
                      day == nil || status == "answered" || request.isMonument else { throw Problem.message("Invalid request status, answer day or fragment") }
                guard plan.prayerValues[uid] == nil, actions.questionFlag(uid) == nil, actions.prayerDetails(uid) == nil,
                      actions.prayerRevisions(uid).isEmpty else { throw Problem.message("That prayer exists without matching accepted provenance") }
                plan.prayerValues[uid] = PrayerOpValue(uid: uid, kind: .request, request: request, state: request.isMonument ? "answered" : status,
                                                      answer: answer, answeredOn: day, removed: false, hasDetails: true)
                plan.prayerImports[uid] = [source]
                return step("Import prayer “\(request.title)” with provenance") {
                    try actions.importPrayer(request, uid: uid, status: status, answeredOn: day, answer: answer, source: source, author: author)
                    return ["prayer": uid, "importedBase": importReceipts(uid, plan: Plan()).first(where: { $0.contentHash == source.contentHash })?.lastImportedRevisionUID ?? ""]
                }
            case "importPrayerUpdate", "importPrayerEvent":
                let parent = try prayerText(op, "prayerUID", required: true)!
                try prayerParent(parent, plan)
                let day = try prayerDay(op, "on", required: true)!
                if name == "importPrayerUpdate" {
                    let text = try prayerText(op, "text", required: true)!
                    _ = try actions.checkedPrayerBody(text)
                    let prefix = "update/\(day)/"
                    let ordinal = String(source.fragmentKey.dropFirst(prefix.count))
                    guard source.fragmentKey.hasPrefix(prefix), ordinal.count >= 4, ordinal.allSatisfy({ "0123456789".contains($0) }),
                          (Int(ordinal) ?? 0) > 0, updateCopies(uid, plan).isEmpty,
                          plan.prayerUpdates[uid] == nil else { throw Problem.message("Conflicting immutable update or invalid fragment; review it first") }
                    plan.prayerUpdates[uid] = try Self.prayerJSON(["prayer": parent, "on": day, "text": text])
                    plan.prayerUpdateValues[uid] = PrayerOpUpdateValue(uid: uid, prayerUID: parent, on: day, text: text, removed: false)
                    plan.prayerImports[uid] = [source]
                    return step("Import prayer update with provenance") {
                        try actions.importPrayerUpdate(uid: uid, prayerUID: parent, on: day, text: text, source: source)
                        return ["update": uid]
                    }
                }
                guard uid == "prayed/\(parent)/\(day)", source.fragmentKey == "last_prayed/\(day)",
                      try prayerText(op, "evidence", required: true) == "imported",
                      eventCopies(uid, plan)
                        .allSatisfy({ $0.prayerUID?.precomposedStringWithCanonicalMapping == parent && $0.personUID == nil && $0.on == day }) else {
                    throw Problem.message("Invalid imported prayer evidence, target/day ID or source fragment")
                }
                plan.prayerImports[uid] = [source]
                let existing = try plannedPrayerEvent(parent, nil, day, plan)
                plan.prayerEventValues[prayerEventKey(parent, nil, day)] = existing ?? Prayers.Event(id: uid, rank: 0, prayerUID: parent, personUID: nil,
                    on: day, evidence: "imported", createdAt: .now, updatedAt: .now, removedAt: nil)
                return step("Import last_prayed evidence with provenance") {
                    try actions.importPrayerEvent(uid: uid, prayerUID: parent, on: day, source: source)
                    return ["event": uid]
                }
            default:
                let day = try prayerDay(op, "on", required: true)!
                let candidate = try prayerText(op, "candidateUID", required: true)!
                guard candidate == "0/imported/\(uid)", try prayerText(op, "sourceKind", required: true) == "imported",
                      try prayerInt(op, "algorithmVersion", default: 1) == 1, source.fragmentKey == "hand/\(day)",
                      handCopies(uid, candidate: candidate, plan).isEmpty else {
                    throw Problem.message("Invalid or conflicting imported hand candidate")
                }
                let (entries, provenance) = try prayerHandPayload(op, plan: plan)
                plan.prayerImports[uid] = [source]
                return step("Import saved hand with raw fence provenance") {
                    try actions.importPrayerHand(uid: uid, on: day, candidateUID: candidate, entriesJSON: entries,
                                                 provenanceJSON: provenance, source: source)
                    return ["hand": uid]
                }
            }
        default: throw Problem.message("Unknown prayer op")
        }
    }

    private func livePrayer(_ uid: String) throws -> PrayerItem {
        guard let item = actions.reviewPrayer(uid), !item.isRemoved else { throw Problem.message("No live prayer with that UID") }
        return item
    }

    private func prayerHandPayload(_ op: [String: Any], plan: Plan) throws -> (String, String) {
        guard let entries = op["entries"] as? [[String: Any]], let raw = op["rawEntries"] as? [[String: Any]],
              let blocks = op["blocks"] as? [[String: Any]], !blocks.isEmpty else { throw Problem.message("An imported hand needs entries, rawEntries and original blocks") }
        func entry(_ row: [String: Any]) throws -> String {
            guard row["prayerUID"] != nil else { throw Problem.message("A hand entry needs prayerUID (text or null)") }
            let label = try prayerText(row, "label", required: true)!
            if let uid = try prayerText(row, "prayerUID", required: false) {
                guard !uid.isEmpty else { throw Problem.message("A resolved hand UID is nonempty") }
                if !plan.assumedPrayerUIDs.contains(uid) {
                    let parent = try plannedPrayer(uid, plan)
                    guard parent.uid == uid else { throw Problem.message("Use an exact hand prayer UID") }
                }
                return "uid/" + uid.precomposedStringWithCanonicalMapping
            }
            return "label/" + label.precomposedStringWithCanonicalMapping
        }
        var seen = Set<String>()
        for row in entries {
            guard Set(row.keys) == ["prayerUID", "label"], seen.insert(try entry(row)).inserted else { throw Problem.message("Display hand entries must have exact fields and no duplicates") }
        }
        var blockIDs = Set<String>()
        for row in blocks {
            guard Set(row.keys) == ["sourcePath", "block", "text"] else { throw Problem.message("Invalid hand block fields") }
            let path = try prayerText(row, "sourcePath", required: true)!
            guard row["text"] is String else { throw Problem.message("A hand block keeps its verbatim text, including empty text") }
            let block = try prayerInt(row, "block", default: 0)
            guard block > 0, blockIDs.insert("\(path.precomposedStringWithCanonicalMapping)/\(block)").inserted else { throw Problem.message("Hand blocks need distinct source/fence identities") }
        }
        var dedup: [[String: Any]] = [], rawSeen = Set<String>()
        for row in raw {
            guard Set(row.keys) == ["prayerUID", "label", "sourcePath", "folder", "block", "list", "position"] else { throw Problem.message("Invalid raw hand fields") }
            let id = try entry(row)
            let path = try prayerText(row, "sourcePath", required: true)!
            guard row["folder"] is String else { throw Problem.message("A hand folder is text") }
            let block = try prayerInt(row, "block", default: 0)
            let list = try prayerInt(row, "list", default: 0)
            let position = try prayerInt(row, "position", default: 0)
            guard block > 0, list > 0, position > 0, blockIDs.contains("\(path.precomposedStringWithCanonicalMapping)/\(block)") else { throw Problem.message("Raw hand positions must refer to an original block and be positive") }
            if rawSeen.insert(id).inserted { dedup.append(["prayerUID": row["prayerUID"]!, "label": row["label"]!]) }
        }
        guard try Self.prayerJSON(dedup).precomposedStringWithCanonicalMapping == Self.prayerJSON(entries).precomposedStringWithCanonicalMapping else { throw Problem.message("Hand display entries must match first occurrences of raw entries") }
        // Import ops/provenance retain their source labels and hashes; saved display entries
        // share the dealer's title snapshot contract.
        let saved = entries.map { ["prayerUID": $0["prayerUID"]!, "title": $0["label"]!] }
        return try (Self.prayerJSON(saved), Self.prayerJSON(["version": 1, "rawEntries": raw, "blocks": blocks]))
    }
}

extension StudyActions {
    /// Reviewed changes append a receipt and retain old child records recoverably. One save
    /// contains the source revision, its provenance, and its encrypted acceptance history.
    func acceptReviewedPrayerImport(_ payload: [String: Any], source: PrayerImportSource, previousHash: String,
                                   baseUID: String?, fields: [String], author: String, hand: (String, String)?, reviewedRequest: Prayers.Request?) throws {
        try requireHistoryNow()

        try prayerTransaction {
        let uid = payload["uid"] as! String
        let versionUID = uid + "/import/" + source.contentHash
        var importedBase: String?
        do {
            switch payload["op"] as! String {
            case "importPrayer":
                guard let item = reviewPrayer(uid), let flag = item.flag, let baseUID,
                      let base = prayerRevisions(uid).first(where: { $0.uid == baseUID }), item.details != nil, let reviewedRequest else {
                    throw Problem.message("The reviewed prayer or imported base is no longer here")
                }
                if fields.contains("body") {
                    let revision = PrayerRevision(uid: versionUID, prayerUID: uid, baseUID: baseUID,
                        body: payload["body"] as! String, author: author)
                    context.insert(revision)
                    importedBase = revision.uid
                } else { importedBase = base.uid }
                var request = Prayers.request(for: item)
                if fields.contains("body") { request.body = payload["body"] as! String }
                if fields.contains("title") { request.title = reviewedRequest.title }
                if fields.contains("subject") {
                    request.subjectKind = reviewedRequest.subjectKind
                    request.personUID = reviewedRequest.personUID; request.personName = reviewedRequest.personName
                }
                if fields.contains("category") { request.category = reviewedRequest.category }
                if fields.contains("priority") { request.priority = reviewedRequest.priority }
                if fields.contains("created"), payload["created"] != nil { request.createdOn = reviewedRequest.createdOn }
                if fields.contains("isMonument"), payload["isMonument"] != nil { request.isMonument = reviewedRequest.isMonument }
                if fields.contains("dailyEnabled"), payload["dailyEnabled"] != nil { request.dailyEnabled = reviewedRequest.dailyEnabled }
                if fields.contains("prayOn"), payload["prayOn"] != nil {
                    let on = payload["prayOn"] as? String
                    request.prayOnKind = on == nil ? "none" : on!.count == 10 ? "date" : "weekday"
                    request.prayOnValue = on?.lowercased() ?? ""
                }
                for row in fetch(PrayerDetails.self, #Predicate { $0.uid == uid }) { applyPrayer(request, to: row, at: .now) }
                if fields.contains("title") { flag.label = request.title }
                let acceptsStatus = fields.contains("status")
                let acceptsAnswer = fields.contains("answer") && payload["answer"] != nil
                let becomesMonument = fields.contains("isMonument") && payload["isMonument"] != nil && request.isMonument
                if acceptsStatus || acceptsAnswer || becomesMonument {
                    let observed = try prayerUIAnswerVersion(uid)
                    let state = becomesMonument ? "answered" : acceptsStatus ? payload["status"] as! String : (item.historyState ?? flag.prayerState)
                    let words = acceptsAnswer ? payload["answer"] as? String ?? "" : item.answer
                    let day = acceptsStatus ? payload["answeredOn"] as? String : item.prayerAnsweredOn
                    if state == "answered" {
                        if observed.answered {
                            if words != observed.answer.text || day != observed.answer.on {
                                try editPrayerUIAnswer(uid, from: observed, on: day, text: words)
                            }
                        } else { try answer(item, text: words, on: .some(day), at: nil) }
                    } else {
                        _ = try preservePrayerAnswer(flag)
                        if acceptsAnswer, let episode = observed.episodeUID, let base = observed.baseUID {
                            _ = try editPrayerAnswer(episodeUID: episode, on: observed.answer.on, text: words, noteUID: observed.answer.noteUID, from: base)
                        } else if acceptsAnswer { flag.answer = words }
                        if acceptsStatus {
                            try appendPrayerState(flag, state: state)
                            flag.prayerState = state; flag.prayerAnsweredOn = nil; flag.answeredAt = nil
                        }
                    }
                }
                advanceFlag(flag, at: .now)
            case "importPrayerUpdate":
                let parent = payload["prayerUID"] as! String, on = payload["on"] as! String
                let prefix = uid + "/import/"
                for row in fetch(PrayerUpdate.self, #Predicate { $0.uid == uid || $0.uid.starts(with: prefix) }) {
                    row.removedAt = .now; row.updatedAt = .now
                }
                context.insert(PrayerUpdate(uid: versionUID, prayerUID: parent, on: on, text: payload["text"] as! String))
            default:
                guard let hand else { throw Problem.message("Missing reviewed hand provenance") }
                let prefix = uid + "/import/"
                for row in fetch(PrayerHand.self, #Predicate { $0.uid == uid || $0.uid.starts(with: prefix) }) {
                    row.removedAt = .now; row.updatedAt = .now
                }
                let replacement = PrayerHand(uid: versionUID, on: payload["on"] as! String,
                    candidateUID: "0/imported/" + versionUID, entriesJSON: hand.0, source: "imported")
                replacement.provenanceJSON = hand.1; context.insert(replacement)
            }
            context.insert(PrayerImportItem(uid: "receipt/" + versionUID, sourcePath: source.sourcePath,
                fragmentKey: source.fragmentKey, contentHash: source.contentHash, recordUID: uid,
                lastImportedRevisionUID: importedBase))
            log("prayer-import-accepted", uid, try ClaudeOps.prayerJSON(["previousHash": previousHash, "fields": fields, "payload": payload]))
            try savePrayerChanges()
        } catch { throw error }
        }
    }
}

extension StudyActions {
    /// Exact UID resolution used by execution checks. Only the owning source note,
    /// its flags, and this request's details, state and answer versions are read.
    func reviewPrayer(_ uid: String, includeRemoved: Bool = false) -> PrayerItem? {
        func reviewed(_ item: PrayerItem) -> PrayerItem? {
            do {
                let states = try prayerVersions(PrayerStateChange.self, targetUID: uid)
                let episodes = try prayerVersions(PrayerAnswerEpisode.self, targetUID: uid)
                var answers: [String: [PrayerAnswerRevision]] = [:]
                for episode in episodes {
                    answers[episode.uid] = try prayerVersions(PrayerAnswerRevision.self, targetUID: episode.uid)
                }
                let projected = projectPrayerHistory(item, states: states, episodes: episodes, answers: answers)
                return includeRemoved || !projected.isRemoved ? projected : nil
            } catch {
                Self.prayerReadFailures[ObjectIdentifier(context)] = error
                return nil
            }
        }
        let flag = questionFlag(uid)
        let details = prayerDetails(uid)
        if let flag, flag.purposeKind != .prayer { return nil }
        if let flag, flag.kind == "request" {
            let item = PrayerItem(flag: flag, details: details)
            return reviewed(item)
        }
        let parts = uid.split(separator: "/", maxSplits: 2)
        let noteUID = flag?.noteUID ?? (parts.count == 3 && parts[0] == "typed" ? String(parts[1]) : "")
        let source = note(noteUID).flatMap { $0.deletedAt == nil ? $0 : nil }
        if let source {
            let flags = Questions.resolvedFlags(fetch(QuestionFlag.self, #Predicate { $0.noteUID == noteUID || $0.uid == uid }))
            if let row = questions(in: [source], purpose: .prayer, flags: flags).first(where: { $0.id == uid }) {
                let item = PrayerItem(row, details: details)
                return reviewed(item)
            }
        }
        guard let flag, details != nil || (includeRemoved && flag.removedAt != nil) else { return nil }
        let item = PrayerItem(flag: flag, note: source, details: details, sourceChanged: true)
        return reviewed(item)
    }

    func reviewedPrayerCorrection(_ event: String, to day: String) -> Bool {
        !fetch(HistoryEvent.self, #Predicate { $0.kind == "prayed-corrected" && $0.itemUID == event && $0.detail == day }).isEmpty
    }

    private func reviewedUpdate(_ uid: String, prayerUID: String, expectedHeads: [String]?) throws -> (PrayerSchema.Development, String?) {
        let copies = try prayerRead(PrayerUpdate.self, #Predicate { $0.uid == uid })
        guard let original = copies.max(by: { $0.updatedAt < $1.updatedAt }),
              copies.allSatisfy({ $0.prayerUID == prayerUID && $0.on == original.on && $0.text == original.text }) else {
            throw Problem.message("The observed update is missing or has conflicting originals")
        }
        let heads = try prayerVersionHeads(PrayerUpdateAmendment.self, targetUID: uid)
        guard heads.count <= 1, expectedHeads.map({ Set($0) == Set(heads.map(\.uid)) }) ?? true else {
            throw Problem.message("The development changed after review; compare its current versions")
        }
        let value = try heads.first.map { try PrayerSchema.decode(PrayerSchema.Development.self, $0.payloadJSON) }
            ?? PrayerSchema.Development(on: original.on, text: original.text, removed: original.removedAt != nil)
        return (value, heads.first?.uid)
    }

    func removeReviewedPrayerUpdate(_ uid: String, prayerUID: String, restore: Bool, expectedHeads: [String]? = nil) throws {
        try requireHistoryNow()

        try prayerTransaction {
            var (value, base) = try reviewedUpdate(uid, prayerUID: prayerUID, expectedHeads: expectedHeads)
            guard value.removed == restore else { return }
            value.removed = !restore
            _ = try amendPrayerUpdate(uid, value, from: base)
            log(restore ? "prayer-update-restored" : "prayer-update-removed", uid, prayerUID)
            try savePrayerChanges()
        }
    }

    func amendReviewedPrayerUpdate(_ original: PrayerUpdate, uid: String, on: String, text: String, expectedHeads: [String]? = nil) throws {
        try requireHistoryNow()

        let oldUID = original.uid
        try prayerTransaction {
            let (value, base) = try reviewedUpdate(oldUID, prayerUID: original.prayerUID, expectedHeads: expectedHeads)
            guard !value.removed else { throw Problem.message("Restore the development before editing it") }
            _ = try amendPrayerUpdate(oldUID, .init(on: on, text: text), from: base, uid: uid)
            log("prayer-update-amended", uid, oldUID)
            try savePrayerChanges()
        }
    }

    func correctReviewedPrayerEvent(_ original: Prayers.Event, to day: String) throws {
        try requireHistoryNow()

        try prayerTransaction {
            try Self.checkPrayerDay(day)
            if reviewedPrayerCorrection(original.id, to: day) { return }
            let target = try resolvedPrayerEvents(on: day).first {
                $0.prayerUID == original.prayerUID && $0.personUID == original.personUID
            }
            guard target == nil || target?.isLive == true else {
                throw Problem.message("Restore the destination prayer record explicitly before correcting to that day")
            }
            try correctPrayerEvent(original, to: day)
            log("prayed-corrected", original.id, day)
            try savePrayerChanges()
        }
    }
}
