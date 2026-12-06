import Foundation
import SwiftData

// Prayer's companion records (docs/prayer-plan.md). UID references only, defaulted attributes,
// encrypted writing, and recoverable removal. Flags remain the single source of answer state.
protocol PrayerRecord: AnyObject {
    var uid: String { get set }
    var rank: Double { get set }
    var createdAt: Date { get set }
    var updatedAt: Date { get set }
    var removedAt: Date? { get set }
}

protocol PrayerArchiveRecord: PrayerRecord { var archiveExtrasJSON: String { get set } }

/// Its uid is its prayer flag's. Field clocks preserve independent edits on duplicate copies.
@Model
final class PrayerDetails: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    @Attribute(.allowsCloudEncryption) var subjectKind: String = "topic"
    var personUID: String?
    var requestedByUID: String?
    @Attribute(.allowsCloudEncryption) var requestedByName: String = ""
    @Attribute(.allowsCloudEncryption) var topicName: String = ""
    var thanksgivingSourceUID: String?
    @Attribute(.allowsCloudEncryption) var personName: String = ""
    @Attribute(.allowsCloudEncryption) var body: String = ""
    @Attribute(.allowsCloudEncryption) var category: String = "personal"
    var priority: String = "normal"
    var prayOnKind: String = "none"
    @Attribute(.allowsCloudEncryption) var prayOnValue: String = ""
    @Attribute(.allowsCloudEncryption) var createdOn: String?
    @Attribute(.allowsCloudEncryption) var dealKey: String = ""
    var isMonument: Bool = false
    var dailyEnabled: Bool = true
    @Attribute(.allowsCloudEncryption) var associationJSON: String = ""
    @Attribute(.allowsCloudEncryption) var scheduleJSON: String = ""
    @Attribute(.allowsCloudEncryption) var requesterJSON: String = ""
    var fieldUpdatedAtJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String) { self.uid = uid }
}

@Model
final class PrayerUpdate: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    var prayerUID: String = ""
    @Attribute(.allowsCloudEncryption) var on: String = ""
    @Attribute(.allowsCloudEncryption) var text: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), prayerUID: String, on: String, text: String) {
        self.uid = uid
        self.prayerUID = prayerUID
        self.on = on
        self.text = text
    }
}

@Model
final class PrayerEvent: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    var prayerUID: String?
    var personUID: String?
    @Attribute(.allowsCloudEncryption) var on: String = ""
    var evidence: String = "tapped"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(prayerUID: String? = nil, personUID: String? = nil, on: String, evidence: String = "tapped") {
        uid = "prayed/\(prayerUID ?? ("person/" + (personUID ?? "")))/\(on)"
        self.prayerUID = prayerUID
        self.personUID = personUID
        self.on = on
        self.evidence = evidence
    }
}

@Model
final class PrayerHand: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    @Attribute(.allowsCloudEncryption) var on: String = ""
    var candidateUID: String = ""
    @Attribute(.allowsCloudEncryption) var entriesJSON: String = "[]"
    /// Imported raw entries and hand blocks. The import lane owns this opaque JSON object's shape.
    @Attribute(.allowsCloudEncryption) var provenanceJSON: String = "{}"
    /// Nil is explicitly unknown for historical hands; never infer from today's policy.
    var timeZoneID: String?
    var dayStart: Date?
    var dayEnd: Date?
    var source: String = "dealt"
    var algorithmVersion: Int = 1
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), on: String, candidateUID: String = UUID().uuidString.lowercased(),
         entriesJSON: String = "[]", source: String = "dealt", algorithmVersion: Int = 1) {
        self.uid = uid
        self.on = on
        self.candidateUID = candidateUID
        self.entriesJSON = entriesJSON
        self.source = source
        self.algorithmVersion = algorithmVersion
    }
}

/// Immutable words with parent/merge references, as NoteRevision.
@Model
final class PrayerRevision: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    var prayerUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var body: String = ""
    @Attribute(.allowsCloudEncryption) var author: String = ""
    var at: Date = Date.now
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), prayerUID: String, baseUID: String? = nil,
         merges: [String] = [], body: String, author: String = "", at: Date = .now) {
        self.uid = uid
        self.prayerUID = prayerUID
        self.baseUID = baseUID
        mergeUIDsJSON = String(data: (try? JSONEncoder().encode(merges)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        self.body = body
        self.author = author
        self.at = at
        createdAt = at
        updatedAt = at
    }

    var mergedUIDs: [String] { (try? JSONDecoder().decode([String].self, from: Data(mergeUIDsJSON.utf8))) ?? [] }
}

@Model
final class PrayerImportItem: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    @Attribute(.allowsCloudEncryption) var sourcePath: String = ""
    @Attribute(.allowsCloudEncryption) var fragmentKey: String = ""
    var contentHash: String = ""
    var recordUID: String = ""
    var lastImportedRevisionUID: String?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), sourcePath: String, fragmentKey: String,
         contentHash: String, recordUID: String, lastImportedRevisionUID: String? = nil) {
        self.uid = uid
        self.sourcePath = sourcePath
        self.fragmentKey = fragmentKey
        self.contentHash = contentHash
        self.recordUID = recordUID
        self.lastImportedRevisionUID = lastImportedRevisionUID
    }
}

@Model
final class PrayerSettings: PrayerArchiveRecord {
    @Attribute(.allowsCloudEncryption) var archiveExtrasJSON: String = "{}"
    var uid: String = ""
    var rank: Double = 0
    var timeZoneID: String = "UTC"
    @Attribute(.allowsCloudEncryption) var setupManifestJSON: String = ""
    var setupConfirmed: Bool = false
    var firstDealConfirmed: Bool = false
    var quota: Int = 5
    var perCategory: Int = 1
    var fieldUpdatedAtJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    static let singletonUID = "prayer-settings"

    init(uid: String = PrayerSettings.singletonUID) { self.uid = uid }
}


// MARK: Archive and native backup restore

extension Prayers {
    @MainActor
    static func exportRows(_ context: ModelContext) throws -> [String: Any] {
        let stamp = ISO8601DateFormatter(); stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func iso(_ date: Date?) -> Any { date.map(stamp.string) ?? NSNull() }
        func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        func common<T: PrayerRecord>(_ row: T) -> [String: Any] {
            var result = (row as? any PrayerArchiveRecord).flatMap { try? JSONSerialization.jsonObject(with: Data($0.archiveExtrasJSON.utf8)) as? [String: Any] } ?? [:]
            result.merge(["id": row.uid, "rank": row.rank, "created_at": iso(row.createdAt),
                          "updated_at": iso(row.updatedAt), "removed_at": iso(row.removedAt)]) { _, new in new }
            return result
        }
        func unique<T: PrayerRecord>(_ rows: [T]) -> [T] {
            Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
                .values.sorted { $0.uid < $1.uid }
        }
        var section: [String: Any] = ["version": 1]
        let detailRows = try all(PrayerDetails.self)
        let detailExtras = Dictionary(detailRows.map { ($0.uid, $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
        section["details"] = details(detailRows).values.sorted { $0.uid < $1.uid }.map { row -> [String: Any] in
            var r: [String: Any] = ["id": row.uid, "rank": row.rank, "created_at": iso(row.createdAt), "updated_at": iso(row.updatedAt), "removed_at": iso(row.removedAt)]
            if let archived = detailExtras[row.uid], let extras = try? JSONSerialization.jsonObject(with: Data(archived.archiveExtrasJSON.utf8)) as? [String: Any] {
                r = extras.merging(r) { _, current in current }
            }
            r["subject_kind"] = row.subjectKind
            r["person_uid"] = row.personUID ?? NSNull()
            r["person_name"] = row.personName
            r["requested_by_uid"] = row.requestedByUID ?? NSNull()
            r["requested_by_name"] = row.requestedByName
            r["topic_name"] = row.topicName
            r["thanksgiving_source_uid"] = row.thanksgivingSourceUID ?? NSNull()
            r["body"] = row.body
            r["category"] = row.category
            r["priority"] = row.priority
            r["pray_on_kind"] = row.prayOnKind
            r["pray_on_value"] = row.prayOnValue
            r["created_on"] = row.createdOn ?? NSNull()
            r["deal_key"] = row.dealKey
            r["is_monument"] = row.isMonument
            r["daily_enabled"] = row.dailyEnabled
            r["association_json"] = row.associationJSON
            r["schedule_json"] = row.scheduleJSON
            r["requester_json"] = row.requesterJSON
            r["field_updated_at_json"] = row.fieldUpdatedAtJSON
            return r
        }
        section["updates"] = unique(try all(PrayerUpdate.self)).map { row -> [String: Any] in
            var r = common(row)
            r["prayer_uid"] = row.prayerUID
            r["on"] = row.on
            r["text"] = row.text
            return r
        }
        section["events"] = try StudyActions(context: context).resolvedPrayerEvents().map { row -> [String: Any] in
            var r: [String: Any] = ["id": row.id, "rank": row.rank, "created_at": iso(row.createdAt),
                                   "updated_at": iso(row.updatedAt), "removed_at": iso(row.removedAt)]
            r["prayer_uid"] = row.prayerUID ?? NSNull()
            r["person_uid"] = row.personUID ?? NSNull()
            r["on"] = row.on
            r["evidence"] = row.evidence
            return r
        }
        section["hands"] = unique(try all(PrayerHand.self)).map { row -> [String: Any] in
            var r = common(row)
            r["on"] = row.on
            r["candidate_uid"] = row.candidateUID
            r["entries_json"] = row.entriesJSON
            r["provenance_json"] = row.provenanceJSON
            r["time_zone_id"] = row.timeZoneID ?? NSNull()
            r["day_start"] = iso(row.dayStart); r["day_end"] = iso(row.dayEnd)
            r["source"] = row.source
            r["algorithm_version"] = row.algorithmVersion
            return r
        }
        section["revisions"] = unique(try all(PrayerRevision.self)).map { row -> [String: Any] in
            var r = common(row)
            r["prayer_uid"] = row.prayerUID
            r["base_uid"] = row.baseUID ?? NSNull()
            r["merge_uids_json"] = row.mergeUIDsJSON
            r["body"] = row.body
            r["author"] = row.author
            r["at"] = iso(row.at)
            return r
        }
        section["import_items"] = unique(try all(PrayerImportItem.self)).map { row -> [String: Any] in
            var r = common(row)
            r["source_path"] = row.sourcePath
            r["fragment_key"] = row.fragmentKey
            r["content_hash"] = row.contentHash
            r["record_uid"] = row.recordUID
            r["last_imported_revision_uid"] = row.lastImportedRevisionUID ?? NSNull()
            return r
        }
        let policies = try all(PrayerSettings.self)
        if policies.contains(where: { $0.uid == PrayerSettings.singletonUID }) {
            let row = settings(policies)
            var r: [String: Any] = ["id": row.uid, "rank": row.rank, "created_at": iso(row.createdAt), "updated_at": iso(row.updatedAt), "removed_at": iso(row.removedAt)]
            if let archived = policies.max(by: { $0.updatedAt < $1.updatedAt }), let extras = try? JSONSerialization.jsonObject(with: Data(archived.archiveExtrasJSON.utf8)) as? [String: Any] { r = extras.merging(r) { _, current in current } }
            r["time_zone_id"] = row.timeZoneID
            r["setup_manifest_json"] = row.setupManifestJSON
            r["setup_confirmed"] = row.setupConfirmed
            r["first_deal_confirmed"] = row.firstDealConfirmed
            r["quota"] = row.quota
            r["per_category"] = row.perCategory
            r["field_updated_at_json"] = row.fieldUpdatedAtJSON
            section["settings"] = [r]
        } else { section["settings"] = [[String: Any]]() }
        section["records"] = try exportVersionRows(context)
        section["schema_revision"] = 2
        return section
    }

    /// Add only missing logical IDs, as the existing native restore does. Never overwrite local
    /// writing or revive local tombstones. Export consolidates physical duplicates before this.
    @MainActor
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        try StudyActions(context: context).prayerTransaction(preservingMetadata: false) { try importCheckedRows(section, context: context) }
    }

    @MainActor private static func importCheckedRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        if let version = section["version"] as? Int, version != 1 {
            throw StudyActions.Problem.message("This prayer backup version isn't supported")
        }
        try validatePrayerRestore(section, context: context)
        var added = 0
        var insertions: [() -> Void] = []
        var dependencies = RestoreDependencies()
        func take<T: PersistentModel & PrayerRecord>(_ type: T.Type, key: String, identity: (T) -> String = { $0.uid },
                                                    make: ([String: Any], String) throws -> T) throws {
            var have = Set(try context.fetch(FetchDescriptor<T>()).map(identity))
            for r in section[key] as? [[String: Any]] ?? [] {
                guard let uid = r["id"] as? String, !uid.isEmpty else { throw StudyActions.Problem.message("A prayer backup record needs its ID") }
                let row = try make(r, uid)
                let logicalID = identity(row)
                guard !have.contains(logicalID) else { continue }
                if let archived = row as? any PrayerArchiveRecord {
                    archived.archiveExtrasJSON = String(decoding: try JSONSerialization.data(withJSONObject: r, options: [.sortedKeys]), as: UTF8.self)
                }
                row.rank = (r["rank"] as? NSNumber)?.doubleValue ?? 0
                row.createdAt = WebImport.date(r["created_at"]) ?? .now
                row.updatedAt = WebImport.date(r["updated_at"]) ?? row.createdAt
                row.removedAt = WebImport.date(r["removed_at"])
                if let update = row as? PrayerUpdate { dependencies.updates.append(update) }
                if let hand = row as? PrayerHand { dependencies.hands.append(hand) }
                if let event = row as? PrayerEvent { dependencies.events.append(event) }
                insertions.append { context.insert(row) }
                have.insert(logicalID)
                added += 1
            }
        }
        try take(PrayerDetails.self, key: "details") { r, uid in
            let row = PrayerDetails(uid: uid)
            row.subjectKind = r["subject_kind"] as? String ?? "topic"
            row.personUID = try (r["person_uid"] as? String).map(PrayerSchema.personUID)
            row.personName = r["person_name"] as? String ?? ""
            row.requestedByUID = try (r["requested_by_uid"] as? String).map(PrayerSchema.personUID)
            row.requestedByName = r["requested_by_name"] as? String ?? ""
            row.topicName = r["topic_name"] as? String ?? ""
            row.thanksgivingSourceUID = r["thanksgiving_source_uid"] as? String
            row.body = r["body"] as? String ?? ""
            row.category = r["category"] as? String ?? "personal"
            row.priority = r["priority"] as? String ?? "normal"
            row.prayOnKind = r["pray_on_kind"] as? String ?? "none"
            row.prayOnValue = r["pray_on_value"] as? String ?? ""
            row.createdOn = r["created_on"] as? String
            row.dealKey = r["deal_key"] as? String ?? ""
            row.isMonument = r["is_monument"] as? Bool ?? false
            row.dailyEnabled = r["daily_enabled"] as? Bool ?? true
            row.associationJSON = r["association_json"] as? String ?? ""
            row.scheduleJSON = r["schedule_json"] as? String ?? ""
            row.requesterJSON = r["requester_json"] as? String ?? ""
            row.fieldUpdatedAtJSON = r["field_updated_at_json"] as? String ?? "{}"
            return row
        }
        try take(PrayerUpdate.self, key: "updates") { r, uid in
            let row = PrayerUpdate(uid: uid, prayerUID: "", on: "", text: "")
            row.prayerUID = r["prayer_uid"] as? String ?? ""
            row.on = r["on"] as? String ?? ""
            row.text = r["text"] as? String ?? ""
            try StudyActions.checkPrayerDay(row.on)
            return row
        }
        try take(PrayerEvent.self, key: "events", identity: {
            ($0.prayerUID == nil ? "person/" : "prayer/") + ($0.prayerUID ?? $0.personUID ?? "") + "/" + $0.on
        }) { r, uid in
            let row = PrayerEvent(on: "")
            row.uid = uid
            row.prayerUID = r["prayer_uid"] as? String
            row.personUID = try (r["person_uid"] as? String).map(PrayerSchema.personUID)
            row.on = r["on"] as? String ?? ""
            row.evidence = r["evidence"] as? String ?? "imported"
            guard (row.prayerUID == nil) != (row.personUID == nil), !(row.prayerUID ?? row.personUID ?? "").isEmpty,
                  ["tapped", "imported"].contains(row.evidence) else {
                throw StudyActions.Problem.message("A prayed record needs one target and valid evidence")
            }
            try StudyActions.checkPrayerDay(row.on)
            return row
        }
        try take(PrayerHand.self, key: "hands") { r, uid in
            let row = PrayerHand(uid: uid, on: "")
            row.on = r["on"] as? String ?? ""
            row.candidateUID = r["candidate_uid"] as? String ?? ""
            row.entriesJSON = r["entries_json"] as? String ?? "[]"
            row.provenanceJSON = r["provenance_json"] as? String ?? "{}"
            row.timeZoneID = r["time_zone_id"] as? String
            row.dayStart = WebImport.date(r["day_start"]); row.dayEnd = WebImport.date(r["day_end"])
            row.source = r["source"] as? String ?? "dealt"
            row.algorithmVersion = r["algorithm_version"] as? Int ?? 1
            try StudyActions.checkPrayerDay(row.on)
            guard (try? JSONSerialization.jsonObject(with: Data(row.entriesJSON.utf8))) is [Any] else {
                throw StudyActions.Problem.message("Prayer history has an unreadable JSON list")
            }
            return row
        }
        try take(PrayerRevision.self, key: "revisions") { r, uid in
            let row = PrayerRevision(uid: uid, prayerUID: "", body: "")
            row.prayerUID = r["prayer_uid"] as? String ?? ""
            row.baseUID = r["base_uid"] as? String
            row.mergeUIDsJSON = r["merge_uids_json"] as? String ?? "[]"
            row.body = r["body"] as? String ?? ""
            row.author = r["author"] as? String ?? ""
            row.at = WebImport.date(r["at"]) ?? .now
            guard (try? JSONSerialization.jsonObject(with: Data(row.mergeUIDsJSON.utf8))) is [Any] else {
                throw StudyActions.Problem.message("Prayer history has an unreadable JSON list")
            }
            return row
        }
        try take(PrayerImportItem.self, key: "import_items") { r, uid in
            let row = PrayerImportItem(uid: uid, sourcePath: "", fragmentKey: "", contentHash: "", recordUID: "")
            row.sourcePath = r["source_path"] as? String ?? ""
            row.fragmentKey = r["fragment_key"] as? String ?? ""
            row.contentHash = r["content_hash"] as? String ?? ""
            row.recordUID = r["record_uid"] as? String ?? ""
            row.lastImportedRevisionUID = r["last_imported_revision_uid"] as? String
            return row
        }
        try take(PrayerSettings.self, key: "settings") { r, uid in
            let row = PrayerSettings(uid: uid)
            row.timeZoneID = r["time_zone_id"] as? String ?? "UTC"
            row.setupManifestJSON = r["setup_manifest_json"] as? String ?? ""
            row.setupConfirmed = r["setup_confirmed"] as? Bool ?? false
            row.firstDealConfirmed = r["first_deal_confirmed"] as? Bool ?? false
            row.quota = r["quota"] as? Int ?? 5
            row.perCategory = r["per_category"] as? Int ?? 1
            row.fieldUpdatedAtJSON = r["field_updated_at_json"] as? String ?? "{}"
            guard uid == PrayerSettings.singletonUID else { throw StudyActions.Problem.message("A prayer settings record has the ID prayer-settings") }
            return row
        }
        let versions = try prepareVersionRows(section["records"] as? [String: Any] ?? [:], context: context, dependencies: dependencies)
        for insert in insertions + versions.insertions { insert() }
        return added + versions.count
    }
}
