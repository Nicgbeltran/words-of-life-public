import Foundation

extension ClaudeOps {
    struct PrayerWU2OpVersion {
        var id: String
        var base: String?
        var merges: [String]
        var json: String
        var at: Date
    }
    static let prayerWU2OpNames: Set<String> = ["prayerPerson", "prayerSession", "prayerSchedule", "prayerView", "prayerDraft", "prayerAnswer", "prayerEnding", "prayerThanksgiving", "prayerDevelopment"]

    /// This is a reviewed transport for the public actions, never a raw model/store writer.
    /// Value-only preflight tracks earlier versions; execution checks the exact graph again.
    func checkPrayerWU2Op(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan, recheck: Bool) throws -> Step {
        func text(_ key: String, required: Bool = false) throws -> String? {
            guard let raw = op[key], !(raw is NSNull) else {
                if required { throw Problem.message("Give “\(key)” as text") }; return nil
            }
            guard let value = raw as? String, !required || !value.isEmpty else { throw Problem.message("Give “\(key)” as text") }
            return value
        }
        func strings(_ key: String, required: Bool = false) throws -> [String] {
            guard let raw = op[key] else {
                if required { throw Problem.message("Give the compared version IDs in “\(key)” (an empty list for a new record)") }; return []
            }
            guard let rows = raw as? [String], Set(rows).count == rows.count else { throw Problem.message("Give distinct version IDs in “\(key)”") }
            return rows
        }
        func payload<P: Decodable>(_ type: P.Type) throws -> P {
            guard let value = op["payload"] as? [String: Any] else { throw Problem.message("Give this feature's complete typed payload") }
            return try PrayerSchema.decode(type, Self.prayerJSON(value))
        }
        func step(_ detail: String, made: [String: String] = [:], _ mutation: @escaping () throws -> [String: String]) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail, made: made), run: {
                if recheck {
                    let checked = try self.checkPrayerOp(index, name, op, Plan(), recheck: false)
                    return try checked.run?() ?? checked.outcome
                }
                return Outcome(index: index, op: name, status: "did", detail: detail, made: try mutation())
            })
        }
        func skip(_ detail: String, made: [String: String] = [:]) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail, made: made), run: nil)
        }
        func parent(_ uid: String) throws -> PrayerOpValue {
            let value = try plannedPrayer(uid, plan)
            guard value.uid == uid, !value.removed else { throw Problem.message("Choose an exact live prayer UID") }
            return value
        }
        func live(_ uid: String) throws -> PrayerItem {
            guard let item = actions.prayer(uid), !item.isRemoved else { throw Problem.message("Restore the request first") }; return item
        }
        func version<T: PrayerVersionRecord, P: Encodable>(_ type: T.Type, target: String, value: P,
            initial: PrayerWU2OpVersion? = nil, write: @escaping (String, String?, [String]) throws -> String) throws -> Step {
            let json = try PrayerSchema.json(value); try PrayerSchema.validate(type, json)
            let base = try text("base"), observed = try strings("observed", required: true), merges = try strings("resolving")
            let id = try text("versionUID") ?? "wu2-op/" + Self.prayerDigest(try Self.prayerJSON(op))
            let key = String(describing: type) + "/" + target
            guard !target.isEmpty, !id.isEmpty else { throw Problem.message("Give nonempty record and version IDs") }
            let persisted = try actions.prayerVersions(type)
            guard !persisted.contains(where: { $0.uid == id && $0.targetUID != target }),
                  !plan.prayerWU2Versions.contains(where: { $0.key.hasPrefix(String(describing: type) + "/") && $0.key != key && $0.value.contains { $0.id == id } }) else {
                throw Problem.message("That version ID belongs to another record")
            }
            var rows = try plan.prayerWU2Versions[key] ?? persisted.filter { $0.targetUID == target }.map {
                PrayerWU2OpVersion(id: $0.uid, base: $0.baseUID, merges: try PrayerSchema.decode([String].self, $0.mergeUIDsJSON), json: $0.payloadJSON, at: $0.createdAt)
            }
            if rows.isEmpty, let initial { rows = [initial] }
            if let old = rows.first(where: { $0.id == id }) {
                guard old.json == json, old.base == base, Set(old.merges) == Set(merges) else { throw Problem.message("That version ID already has different writing") }
                return skip("This reviewed version is already saved", made: ["version": id, "target": target])
            }
            let replaced = Set(rows.compactMap(\.base) + rows.flatMap(\.merges))
            let heads = Set(rows.filter { !replaced.contains($0.id) }.map(\.id))
            guard heads == Set(observed), base.map(heads.contains) ?? rows.isEmpty,
                  Set(merges).isSubset(of: heads), heads.count <= 1 || Set(merges) == heads else {
                throw Problem.message("The compared versions changed. Read all heads and explicitly resolve conflicts before saving.")
            }
            rows.append(.init(id: id, base: base, merges: merges, json: json, at: .now)); plan.prayerWU2Versions[key] = rows
            return step("Save reviewed \(name) version", made: ["version": id, "target": target]) {
                let saved = try write(id, base, merges)
                return ["version": saved, "target": target]
            }
        }
        switch name {
        case "prayerPerson":
            let p = try payload(PrayerSchema.PersonCard.self)
            return try version(PrayerPersonCard.self, target: p.personUID, value: p) { id, base, merges in
                try self.actions.savePrayerWU2Person(p, from: base, resolving: merges, uid: id).uid
            }
        case "prayerSession":
            let p = try payload(PrayerSchema.Addition.self)
            if let uid = p.prayerUID { _ = try parent(uid) }
            let target = p.on + "/" + (p.prayerUID ?? p.personUID ?? "")
            return try version(PrayerSessionAddition.self, target: target, value: p) { id, base, merges in
                try self.actions.savePrayerWU2SessionVersion(p, from: base, resolving: merges, uid: id).uid
            }
        case "prayerSchedule":
            let uid = try text("prayer", required: true)!; _ = try parent(uid)
            let p = try payload(PrayerSchema.Schedule.self)
            let observed = try strings("observed", required: true)
            return try version(PrayerSchedule.self, target: uid, value: p) { id, base, merges in
                try self.actions.savePrayerWU2Schedule(uid, value: p, from: base, observed: observed, resolving: !merges.isEmpty, versionUID: id)
                return id
            }
        case "prayerView":
            let uid = try text("uid", required: true)!, p = try payload(PrayerSchema.NamedView.self)
            _ = try PrayerWU2.selection(p)
            return try version(PrayerNamedView.self, target: uid, value: p) { id, base, merges in
                try self.actions.savePrayerWU2View(uid, p, from: base, resolving: merges, versionUID: id).uid
            }
        case "prayerDevelopment":
            let uid = try text("update", required: true)!
            guard let original = try plannedPrayerUpdate(uid, plan) else { throw Problem.message("Read the original development first") }
            _ = try parent(original.prayerUID)
            let p = try payload(PrayerSchema.Development.self)
            return try version(PrayerUpdateAmendment.self, target: uid, value: p) { id, base, merges in
                try self.actions.amendPrayerUpdate(uid, p, from: base, resolving: merges, uid: id).uid
            }
        case "prayerDraft":
            let uid = try text("uid", required: true)!, action = try text("action") ?? "save"
            guard ["save", "apply"].contains(action) else { throw Problem.message("prayerDraft action is save or apply") }
            if action == "save" {
                let p = try payload(PrayerSchema.WritingDraft.self)
                guard p.disposition != "applied" else { throw Problem.message("Apply a draft with a reviewed change, not a disposition alone") }
                return try version(PrayerWritingDraft.self, target: uid, value: p) { id, base, merges in
                    try self.actions.savePrayerWU2Draft(uid, p, from: base, resolving: merges, versionUID: id).uid
                }
            }
            guard let base = try text("base", required: true), let row = try actions.prayerVersions(PrayerWritingDraft.self, targetUID: uid).first(where: { $0.uid == base }) else {
                throw Problem.message("Read the saved draft before applying it")
            }
            var p = try PrayerSchema.decode(PrayerSchema.WritingDraft.self, row.payloadJSON)
            guard p.disposition == "pending", let change = op["change"] as? [String: Any], let changeName = change["op"] as? String,
                  ["prayer", "prayerAnswer", "prayerEnding", "prayerThanksgiving", "prayerDevelopment"].contains(changeName) else {
                throw Problem.message("Applying a pending draft requires an explicitly reviewed prayer change")
            }
            if changeName == "prayer", !["add", "edit", "update", "answer", "rest"].contains(change["action"] as? String ?? "") {
                throw Problem.message("Choose the writing change this draft applies")
            }
            var envelope = try PrayerSchema.decode(PrayerUIDraft.self, p.writing)
            guard envelope.id == uid, envelope.prayerUID == p.sourceUID, envelope.baseUID == p.observedBaseUID else { throw Problem.message("Keep the draft's original identity when applying it") }
            guard ["add", "edit", "update", "answer", "episode-answer", "amendment", "ending"].contains(envelope.kind) else {
                throw Problem.message("Continue this multi-row or specialized draft in its native editor; a single change cannot apply all of its fields")
            }
            if envelope.kind != "add", envelope.prayerUID == nil { throw Problem.message("The draft's original request identity is missing; its writing is kept") }
            let changeAction = change["action"] as? String
            switch envelope.kind {
            case "add":
                if envelope.prayerUID != nil || envelope.fields["thanksgivingSourceUID"] != nil {
                    guard changeName == "prayerThanksgiving" else { throw Problem.message("Use the linked thanksgiving action") }
                } else { guard changeName == "prayer", changeAction == "add" else { throw Problem.message("Apply a new request draft as a new request") } }
            case "update": guard changeName == "prayer", changeAction == "update" else { throw Problem.message("Apply this development to its original request") }
            case "answer": guard (changeName == "prayer" && changeAction == "answer") || changeName == "prayerAnswer" else { throw Problem.message("Apply this answer to its original request") }
            case "amendment":
                let entry = try PrayerSchema.decode(PrayerUI.TimelineEntry.self, envelope.fields["entry"] ?? "")
                guard changeName == "prayerDevelopment", change["update"] as? String == entry.id else { throw Problem.message("Keep the original development identity") }
            case "ending":
                let rests = envelope.fields["resting"] == "true"
                guard rests ? (changeName == "prayer" && changeAction == "rest") : changeName == "prayerEnding" else { throw Problem.message("Keep the draft's reviewed ending kind") }
            default: break
            }
            if envelope.kind == "edit" {
                guard changeName == "prayer", change["action"] as? String == "edit", change["base"] as? String == envelope.baseUID else { throw Problem.message("Keep the edit's original request and observed base") }
            }
            if envelope.kind == "episode-answer" {
                guard changeName == "prayerAnswer", change["episode"] as? String == envelope.fields["episodeUID"] else { throw Problem.message("Keep the original answer episode") }
            }
            if let source = envelope.prayerUID {
                let changedTarget: String?
                if changeName == "prayerAnswer" { changedTarget = (change["payload"] as? [String: Any])?["prayerUID"] as? String }
                else if changeName == "prayerDevelopment", let update = change["update"] as? String { changedTarget = try plannedPrayerUpdate(update, plan)?.prayerUID }
                else { changedTarget = change["prayer"] as? String }
                guard changedTarget == source else { throw Problem.message("This continuation belongs to another prayer; keep its original identity") }
            }
            if let source = envelope.fields["thanksgivingSourceUID"] {
                guard changeName == "prayerThanksgiving", change["prayer"] as? String == source else { throw Problem.message("Keep the thanksgiving source and its answer history") }
            }
            envelope.fields["appliedChange"] = try Self.prayerJSON(change)
            p.writing = try PrayerSchema.json(envelope)
            p.disposition = "applied"
            let applyID = try text("versionUID") ?? "wu2-op/" + Self.prayerDigest(try Self.prayerJSON(op))
            if let saved = try actions.prayerVersions(PrayerWritingDraft.self).first(where: { $0.uid == applyID }) {
                guard saved.targetUID == uid, saved.baseUID == base, saved.payloadJSON == (try PrayerSchema.json(p)),
                      Set(try PrayerSchema.decode([String].self, saved.mergeUIDsJSON)) == Set(try strings("resolving")) else { throw Problem.message("That applied version belongs to a different reviewed change") }
                return skip("This reviewed draft change is already applied", made: ["version": applyID, "target": uid])
            }
            if changeName == "prayer", change["action"] as? String == "add" {
                var request = try prayerRequest(change)
                let addedUID: String
                if let supplied = change["uid"] as? String { addedUID = supplied }
                else { addedUID = "prayer/" + Self.prayerDigest(try Self.prayerJSON(change)) }
                if request.dealKey.isEmpty { request.dealKey = addedUID }
                let current = plan.prayerValues[addedUID] ?? plan.prayerIndex?.values[addedUID]
                if let current { guard !current.removed, current.request == request else { throw Problem.message("That new-request ID already has different writing; keep the draft and review an edit") } }
            }
            let mutation = try checkPrayerOp(index, changeName, change, plan, recheck: recheck)
            return try version(PrayerWritingDraft.self, target: uid, value: p) { id, base, merges in
                try self.actions.prayerTransaction {
                    _ = try mutation.run?()
                    return try self.actions.savePrayerWU2Draft(uid, p, from: base, resolving: merges, versionUID: id).uid
                }
            }
        case "prayerAnswer":
            let episodeUID = try text("episode", required: true)!
            guard let episode = try actions.prayerVersions(PrayerAnswerEpisode.self).first(where: { $0.uid == episodeUID }) else { throw Problem.message("Read the original answer episode first") }
            let source = try PrayerSchema.decode(PrayerSchema.Answer.self, episode.payloadJSON)
            let p = try payload(PrayerSchema.Answer.self)
            guard p.prayerUID == source.prayerUID else { throw Problem.message("Keep the answer's original prayer identity") }
            try actions.checkAnswer(text: p.text, noteUID: .some(p.noteUID))
            let original = PrayerWU2OpVersion(id: episode.uid, base: nil, merges: [], json: episode.payloadJSON, at: episode.createdAt)
            return try version(PrayerAnswerRevision.self, target: episodeUID, value: p, initial: original) { id, base, merges in
                try self.actions.editPrayerAnswer(episodeUID: episodeUID, on: p.on, text: p.text, noteUID: p.noteUID, from: base!, resolving: merges, uid: id).uid
            }
        case "prayerEnding":
            let uid = try text("prayer", required: true)!, p = try payload(PrayerSchema.State.self)
            guard !plan.prayerStateTransitions.contains(uid) else { throw Problem.message("Read the new state heads after the earlier transition before preparing this ending") }
            var value = try parent(uid)
            guard ["situation-changed", "no-longer-current"].contains(p.state), let day = p.on,
                  p.answerEpisodeUID == nil, p.resumeOn == nil else { throw Problem.message("Choose an honest ending and its exact day") }
            value.state = p.state; value.answeredOn = nil; plan.prayerValues[uid] = value
            // State writes go through endPrayer, preserving earlier episodes and mutable caches.
            let observed = try strings("observed", required: true)
            let heads = try actions.prayerVersionHeads(PrayerStateChange.self, targetUID: uid)
            try PrayerSchema.validate(PrayerStateChange.self, PrayerSchema.json(p))
            if heads.count == 1, try PrayerSchema.decode(PrayerSchema.State.self, heads[0].payloadJSON) == p { return skip("Prayer already has this ending") }
            guard Set(heads.map(\.uid)) == Set(observed), heads.count <= 1 else { throw Problem.message("Compare the current state before ending this prayer") }
            plan.prayerStateTransitions.insert(uid)
            return step("End prayer: \(p.state)") {
                try self.actions.prayerTransaction {
                    try self.actions.prayerWU2Check(PrayerStateChange.self, target: uid, observed: observed)
                    try self.actions.endPrayer(live(uid), disposition: p.state, on: day, explanation: p.explanation)
                }
                return ["prayer": uid]
            }
        case "prayerThanksgiving":
            let sourceUID = try text("prayer", required: true)!, source = try parent(sourceUID)
            let request = try prayerRequest(op)
            guard !request.isMonument, request.prayOnKind == "none" else { throw Problem.message("Thanksgiving continues as an ordinary request") }
            let receipt = try text("draftUID") ?? Self.prayerDigest(try Self.prayerJSON(op))
            let saved = try actions.prayerVersions(PrayerWritingDraft.self, targetUID: receipt)
            if let row = saved.first(where: { (try? PrayerSchema.decode(PrayerSchema.WritingDraft.self, $0.payloadJSON).disposition) == "applied" }) {
                let draft = try PrayerSchema.decode(PrayerUIDraft.self, PrayerSchema.decode(PrayerSchema.WritingDraft.self, row.payloadJSON).writing)
                guard draft.prayerUID == sourceUID, draft.request == request else { throw Problem.message("That thanksgiving receipt belongs to different writing") }
                return skip("Thanksgiving already saved", made: ["prayer": draft.fields["appliedUID"] ?? ""])
            }
            guard source.state == "answered" else { throw Problem.message("Choose an answered prayer for thanksgiving") }
            guard !plan.prayerStateTransitions.contains(sourceUID) else { throw Problem.message("Read the new answer state before preparing thanksgiving") }
            let observed = try strings("observed", required: true)
            try actions.prayerWU2Check(PrayerStateChange.self, target: sourceUID, observed: observed)
            var draft = PrayerUIDraft(id: receipt, kind: "add", prayerUID: sourceUID); draft.request = request
            return step("Continue in thanksgiving") {
                try self.actions.prayerTransaction {
                    try self.actions.prayerWU2Check(PrayerStateChange.self, target: sourceUID, observed: observed)
                    return ["prayer": try self.actions.addPrayerUIThanksgiving(sourceUID: sourceUID, request: request, draft: draft).uid]
                }
            }
        default: throw Problem.message("Unknown prayer feature op")
        }
    }
}

extension StudyActions {
    @discardableResult func savePrayerWU2Person(_ value: PrayerSchema.PersonCard, from base: String?, resolving: [String], uid: String) throws -> PrayerPersonCard {
        try requireHistoryNow()

        return try setPersonPrayerCard(value, from: base, resolving: resolving, uid: uid)
    }
    @discardableResult func savePrayerWU2SessionVersion(_ value: PrayerSchema.Addition, from base: String?, resolving: [String], uid: String) throws -> PrayerSessionAddition {
        try requireHistoryNow()

        return try addToPrayerSession(value, from: base, resolving: resolving, uid: uid)
    }
    @discardableResult func savePrayerWU2View(_ target: String, _ value: PrayerSchema.NamedView, from base: String?, resolving: [String], versionUID: String) throws -> PrayerNamedView {
        try requireHistoryNow()

        _ = try PrayerWU2.selection(value)
        return try savePrayerView(uid: target, value, from: base, resolving: resolving, versionUID: versionUID)
    }
    @discardableResult func savePrayerWU2Draft(_ target: String, _ value: PrayerSchema.WritingDraft, from base: String?, resolving: [String], versionUID: String) throws -> PrayerWritingDraft {
        try requireHistoryNow()

        return try savePrayerDraft(uid: target, value, from: base, resolving: resolving, versionUID: versionUID)
    }
}
