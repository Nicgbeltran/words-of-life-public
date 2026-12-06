import Foundation
import SwiftData

extension Prayers {
    @MainActor static func exportVersionRows(_ context: ModelContext) throws -> [String: Any] {
        let stamp = ISO8601DateFormatter(); stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func rows<T: PrayerVersionRecord>(_ type: T.Type) throws -> [[String: Any]] {
            let values = try StudyActions(context: context).prayerVersions(type)
            return values.sorted { $0.uid < $1.uid }.map {
                ["id": $0.uid, "target_uid": $0.targetUID, "base_uid": $0.baseUID ?? NSNull(),
                 "merge_uids_json": $0.mergeUIDsJSON, "payload_json": $0.payloadJSON, "rank": $0.rank,
                 "created_at": stamp.string(from: $0.createdAt), "updated_at": stamp.string(from: $0.updatedAt),
                 "removed_at": $0.removedAt.map(stamp.string) ?? NSNull()] as [String: Any]
            }
        }
        return try [
            "PrayerMetadataVersion": rows(PrayerMetadataVersion.self),
            "PrayerAnswerEpisode": rows(PrayerAnswerEpisode.self),
            "PrayerAnswerRevision": rows(PrayerAnswerRevision.self),
            "PrayerStateChange": rows(PrayerStateChange.self),
            "PrayerEventChange": rows(PrayerEventChange.self),
            "PrayerUpdateAmendment": rows(PrayerUpdateAmendment.self),
            "PrayerPersonCard": rows(PrayerPersonCard.self),
            "PrayerSessionAddition": rows(PrayerSessionAddition.self),
            "PrayerSchedule": rows(PrayerSchedule.self),
            "PrayerNamedView": rows(PrayerNamedView.self),
            "PrayerSharingPermission": rows(PrayerSharingPermission.self),
            "PrayerHandAlias": rows(PrayerHandAlias.self),
            "PrayerPassageAttachment": rows(PrayerPassageAttachment.self),
            "PrayerRequestRedirect": rows(PrayerRequestRedirect.self),
            "PrayerWritingDraft": rows(PrayerWritingDraft.self),
            "PrayerDisclosureBoundary": rows(PrayerDisclosureBoundary.self),
            "PrayerSharedReading": rows(PrayerSharedReading.self),
            "PrayerReminderPolicy": rows(PrayerReminderPolicy.self)
        ]
    }

    /// Decode and validate the complete version graph before inserting any row, including rows
    /// whose IDs already exist. A corrupt duplicate must not hide behind additive import.
    struct RestoreDependencies {
        var updates: [PrayerUpdate] = []
        var hands: [PrayerHand] = []
        var events: [PrayerEvent] = []
    }
    @MainActor static func prepareVersionRows(_ section: [String: Any], context: ModelContext,
                                              dependencies: RestoreDependencies = RestoreDependencies()) throws -> (count: Int, insertions: [() -> Void]) {
        var pending: [() -> Void] = []; var count = 0
        let flags = Set(try context.fetch(FetchDescriptor<QuestionFlag>()).map(\.uid))
        let updates = Set((try context.fetch(FetchDescriptor<PrayerUpdate>()) + dependencies.updates).map(\.uid))
        let hands = try context.fetch(FetchDescriptor<PrayerHand>()) + dependencies.hands
        let events = Set((try context.fetch(FetchDescriptor<PrayerEvent>()) + dependencies.events).map { StudyActions.prayerEventKey(prayerUID: $0.prayerUID, personUID: $0.personUID, on: $0.on) })
        let notes = Set(try context.fetch(FetchDescriptor<Note>()).map(\.uid))
        let episodeParents = Dictionary((try context.fetch(FetchDescriptor<PrayerAnswerEpisode>()).map { ($0.uid, $0.targetUID) })
            + (section["PrayerAnswerEpisode"] as? [[String: Any]] ?? []).compactMap { r in
                guard let uid = r["id"] as? String, let parent = r["target_uid"] as? String else { return nil }
                return (uid, parent)
            }, uniquingKeysWith: { a, _ in a })
        let episodes = Set((section["PrayerAnswerEpisode"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
            .union(try context.fetch(FetchDescriptor<PrayerAnswerEpisode>()).map(\.uid))
        var redirects = try context.fetch(FetchDescriptor<PrayerRequestRedirect>())
        func take<T: PrayerVersionRecord>(_ type: T.Type, _ key: String) throws {
            guard section[key] == nil || section[key] is [[String: Any]] else { throw StudyActions.Problem.message("A prayer version section is not a record list") }
            let existing = try context.fetch(FetchDescriptor<T>())
            let incoming = section[key] as? [[String: Any]] ?? []
            var graph = Dictionary(existing.map { ($0.uid, ($0.targetUID, $0.baseUID, $0.mergeUIDsJSON)) }, uniquingKeysWith: { a, _ in a })
            var seen = Set<String>()
            for r in incoming {
                guard let id = r["id"] as? String, !id.isEmpty, seen.insert(id).inserted,
                      let target = r["target_uid"] as? String, !target.isEmpty,
                      let json = r["payload_json"] as? String, let created = WebImport.date(r["created_at"]),
                      let updated = WebImport.date(r["updated_at"]), let merges = r["merge_uids_json"] as? String,
                      let rank = (r["rank"] as? NSNumber)?.doubleValue, rank.isFinite else {
                    throw StudyActions.Problem.message("A prayer version has missing or invalid fields")
                }
                try PrayerSchema.validate(type, json)
                if type is PrayerAnswerEpisode.Type || type is PrayerAnswerRevision.Type {
                    let answer = try PrayerSchema.decode(PrayerSchema.Answer.self, json)
                    if let note = answer.noteUID { try PrayerSchema.check(notes.contains(note), "An answer's linked note is missing") }
                }
                let parents = try PrayerSchema.decode([String].self, merges)
                try PrayerSchema.check(Set(parents).count == parents.count && !parents.contains(id), "A prayer version has duplicate or self parents")
                let base = r["base_uid"] as? String
                try PrayerSchema.check(base != id, "A prayer version cannot build on itself")
                graph[id] = (target, base, merges)
                if let old = existing.first(where: { $0.uid == id }) {
                    try PrayerSchema.check(old.targetUID == target && old.payloadJSON == json && old.baseUID == base && old.mergeUIDsJSON == merges, "A prayer version ID has conflicting immutable contents")
                    continue
                }
                let row = T(uid: id, targetUID: target, baseUID: base, payloadJSON: json, at: created)
                row.updatedAt = updated; row.rank = rank; row.removedAt = WebImport.date(r["removed_at"])
                if let raw = r["removed_at"], !(raw is NSNull) { try PrayerSchema.check(row.removedAt != nil, "A removal timestamp is unreadable") }
                switch type {
                case is PrayerAnswerEpisode.Type:
                    let p = try PrayerSchema.decode(PrayerSchema.Answer.self, json)
                    try PrayerSchema.check(flags.contains(target) && p.prayerUID == target, "An answer's parent prayer is missing")
                case is PrayerAnswerRevision.Type:
                    let p = try PrayerSchema.decode(PrayerSchema.Answer.self, json)
                    try PrayerSchema.check(episodes.contains(target) && flags.contains(p.prayerUID) && episodeParents[target] == p.prayerUID, "An answer revision's episode is missing or belongs to another prayer")
                case is PrayerMetadataVersion.Type, is PrayerStateChange.Type, is PrayerSchedule.Type, is PrayerSharingPermission.Type:
                    try PrayerSchema.check(flags.contains(target), "A prayer version's parent is missing")
                case is PrayerUpdateAmendment.Type: try PrayerSchema.check(updates.contains(target), "An amendment's original update is missing")
                case is PrayerEventChange.Type: try PrayerSchema.check(events.contains(target), "A correction's original prayed record is missing")
                case is PrayerPersonCard.Type:
                    let p = try PrayerSchema.decode(PrayerSchema.PersonCard.self, json); try PrayerSchema.check(target == p.personUID, "A person card's identity differs from its target")
                case is PrayerHandAlias.Type:
                    let p = try PrayerSchema.decode(PrayerSchema.Alias.self, json)
                    guard let h = hands.first(where: { $0.uid == p.handUID }) else { throw StudyActions.Problem.message("An alias's original hand is missing") }
                    let entries = try JSONDecoder().decode([HandEntry].self, from: Data(h.entriesJSON.utf8))
                    try PrayerSchema.check(entries.indices.contains(p.index) && entries[p.index].title == p.originalTitle && flags.contains(p.prayerUID), "An alias does not match its original entry")
                case is PrayerRequestRedirect.Type:
                    let p = try PrayerSchema.decode(PrayerSchema.Redirect.self, json); try PrayerSchema.check(flags.contains(target) && flags.contains(p.destinationUID) && target != p.destinationUID, "A merge's prayer identities are invalid")
                case is PrayerSessionAddition.Type:
                    let p = try PrayerSchema.decode(PrayerSchema.Addition.self, json); try PrayerSchema.check(p.prayerUID.map(flags.contains) ?? true, "A session addition's prayer is missing")
                default: break
                }
                if let redirect = row as? PrayerRequestRedirect { redirects.append(redirect) }
                pending.append { context.insert(row) }; count += 1
            }
            for (id, value) in graph {
                var path = Set<String>()
                func visit(_ uid: String) throws {
                    guard path.insert(uid).inserted else { throw StudyActions.Problem.message("A prayer revision graph contains a cycle") }
                    guard let node = graph[uid], node.0 == value.0 else { throw StudyActions.Problem.message("A prayer revision parent is missing or belongs to another target") }
                    let parents = (node.1.map { [$0] } ?? []) + (try PrayerSchema.decode([String].self, node.2))
                    for parent in parents { try visit(parent) }
                    path.remove(uid)
                }
                try visit(id)
            }
        }
        try take(PrayerMetadataVersion.self, "PrayerMetadataVersion")
        try take(PrayerAnswerEpisode.self, "PrayerAnswerEpisode")
        try take(PrayerAnswerRevision.self, "PrayerAnswerRevision")
        try take(PrayerStateChange.self, "PrayerStateChange")
        try take(PrayerEventChange.self, "PrayerEventChange")
        try take(PrayerUpdateAmendment.self, "PrayerUpdateAmendment")
        try take(PrayerPersonCard.self, "PrayerPersonCard")
        try take(PrayerSessionAddition.self, "PrayerSessionAddition")
        try take(PrayerSchedule.self, "PrayerSchedule")
        try take(PrayerNamedView.self, "PrayerNamedView")
        try take(PrayerSharingPermission.self, "PrayerSharingPermission")
        try take(PrayerHandAlias.self, "PrayerHandAlias")
        try take(PrayerPassageAttachment.self, "PrayerPassageAttachment")
        try take(PrayerRequestRedirect.self, "PrayerRequestRedirect")
        // Validate the effective combined graph, including all concurrent active heads. Revision
        // parents alone do not reveal A -> B -> A. Removed/superseded redirects add no edge.
        var destinations: [String: Set<String>] = [:]
        for (target, rows) in Dictionary(grouping: redirects, by: \.targetUID) {
            for row in try StudyActions.prayerVersionHeads(rows) {
                let payload = try PrayerSchema.decode(PrayerSchema.Redirect.self, row.payloadJSON)
                if !payload.removed { destinations[target, default: []].insert(payload.destinationUID) }
            }
        }
        var visiting = Set<String>(), visited = Set<String>()
        func visitRedirect(_ uid: String) throws {
            guard !visiting.contains(uid) else { throw StudyActions.Problem.message("Prayer redirects form a cycle; nothing was imported") }
            if visited.contains(uid) { return }
            visiting.insert(uid)
            for destination in destinations[uid] ?? [] { try visitRedirect(destination) }
            visiting.remove(uid); visited.insert(uid)
        }
        for uid in destinations.keys { try visitRedirect(uid) }
        try take(PrayerWritingDraft.self, "PrayerWritingDraft")
        try take(PrayerDisclosureBoundary.self, "PrayerDisclosureBoundary")
        try take(PrayerSharedReading.self, "PrayerSharedReading")
        try take(PrayerReminderPolicy.self, "PrayerReminderPolicy")
        return (count, pending)
    }
}
