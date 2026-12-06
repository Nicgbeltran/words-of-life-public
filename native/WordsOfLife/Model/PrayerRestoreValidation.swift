import Foundation
import SwiftData

extension Prayers {
    @MainActor static func validatePrayerRestore(_ section: [String: Any], context: ModelContext) throws {
        guard section["records"] == nil || section["records"] is [String: Any] else { throw StudyActions.Problem.message("Prayer version records must be an object") }
        let actions = StudyActions(context: context)
        let flags = Set(try actions.prayerRead(QuestionFlag.self).map(\.uid))
        let notes = Set(try actions.prayerRead(Note.self).map(\.uid))
        let localRevisions = try actions.prayerRead(PrayerRevision.self)
        var graph = Dictionary(localRevisions.map { ($0.uid, ($0.prayerUID, $0.baseUID, $0.mergedUIDs)) }, uniquingKeysWith: { a, _ in a })
        func rows(_ key: String) throws -> [[String: Any]] {
            guard section[key] == nil || section[key] is [[String: Any]] else { throw StudyActions.Problem.message("Prayer \(key) must be a record list") }
            return section[key] as? [[String: Any]] ?? []
        }
        for key in ["details", "updates", "events", "hands", "revisions", "import_items", "settings"] {
            var seen = Set<String>()
            for r in try rows(key) {
                guard let id = r["id"] as? String, !id.isEmpty, !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                    throw StudyActions.Problem.message("A prayer record has an invalid or repeated ID")
                }
                let identity = key == "events" ? StudyActions.prayerEventKey(prayerUID: r["prayer_uid"] as? String, personUID: r["person_uid"] as? String, on: r["on"] as? String ?? "") : id
                try PrayerSchema.check(seen.insert(identity).inserted, "A prayer backup repeats a logical record")
                let textFields = ["setup_manifest_json", "association_json", "schedule_json", "requester_json", "subject_kind", "person_uid", "person_name", "requested_by_uid", "requested_by_name", "topic_name", "thanksgiving_source_uid", "body", "category", "priority", "pray_on_kind", "pray_on_value", "created_on", "deal_key", "prayer_uid", "on", "text", "evidence", "candidate_uid", "entries_json", "provenance_json", "source", "time_zone_id", "base_uid", "merge_uids_json", "author", "source_path", "fragment_key", "content_hash", "record_uid", "last_imported_revision_uid"]
                for field in textFields {
                    if let raw = r[field], !(raw is NSNull) { try PrayerSchema.check(raw is String, "A prayer text field has the wrong type") }
                }
                for field in ["daily_enabled", "is_monument", "setup_confirmed", "first_deal_confirmed"] {
                    if let raw = r[field] { try PrayerSchema.check((raw as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true, "A prayer switch must be true or false") }
                }
                if let rank = r["rank"] { try PrayerSchema.check((rank as? NSNumber)?.doubleValue.isFinite == true, "A prayer rank is not finite") }
                for field in ["created_at", "updated_at", "removed_at", "at"] {
                    if let raw = r[field], !(raw is NSNull) { try PrayerSchema.check(WebImport.date(raw) != nil, "A prayer timestamp cannot be read") }
                }
                if let json = r["field_updated_at_json"] {
                    guard let text = json as? String else { throw StudyActions.Problem.message("Prayer clocks must be JSON text") }
                    let clocks = try PrayerSchema.decode([String: Double].self, text)
                    try PrayerSchema.check(clocks.values.allSatisfy(\.isFinite), "Prayer clocks are not finite")
                }
                switch key {
                case "details":
                    try PrayerSchema.check(flags.contains(id), "A prayer companion's flag is missing")
                    var request = Request(title: actions.questionFlag(id)?.label.isEmpty == false ? actions.questionFlag(id)!.label : "Prayer", body: r["body"] as? String ?? "")
                    request.subjectKind = r["subject_kind"] as? String ?? "topic"; request.personUID = r["person_uid"] as? String; request.personName = r["person_name"] as? String ?? ""
                    request.category = r["category"] as? String ?? "personal"; request.priority = r["priority"] as? String ?? "normal"
                    request.prayOnKind = r["pray_on_kind"] as? String ?? "none"; request.prayOnValue = r["pray_on_value"] as? String ?? ""; request.createdOn = r["created_on"] as? String
                    let atomic = PrayerDetails(uid: id)
                    atomic.associationJSON = r["association_json"] as? String ?? ""
                    atomic.scheduleJSON = r["schedule_json"] as? String ?? ""
                    atomic.requesterJSON = r["requester_json"] as? String ?? ""
                    try validateAtomicValues(atomic)
                    _ = try actions.checkedPrayer(request)
                    try PrayerSchema.check(request.personUID == nil || request.subjectKind == "person", "A person identity needs a person subject")
                    if let uid = r["requested_by_uid"] as? String { _ = try PrayerSchema.personUID(uid) }
                    if let uid = r["thanksgiving_source_uid"] as? String { try PrayerSchema.check(flags.contains(uid), "A thanksgiving source is missing") }
                case "updates", "revisions":
                    guard let parent = r["prayer_uid"] as? String, flags.contains(parent) else { throw StudyActions.Problem.message("A prayer history parent is missing") }
                    if key == "updates" {
                        try StudyActions.checkPrayerDay(r["on"] as? String ?? ""); _ = try actions.checkedPrayerBody(r["text"] as? String ?? "")
                    } else {
                        _ = try actions.checkedPrayerBody(r["body"] as? String ?? "")
                        let merges = try PrayerSchema.decode([String].self, r["merge_uids_json"] as? String ?? "[]")
                        try PrayerSchema.check(Set(merges).count == merges.count && !merges.contains(id), "Prayer revision parents repeat or reference themselves")
                        graph[id] = (parent, r["base_uid"] as? String, merges)
                    }
                case "events":
                    let prayer = r["prayer_uid"] as? String, person = r["person_uid"] as? String
                    try PrayerSchema.check((prayer == nil) != (person == nil), "A prayed record needs exactly one target")
                    if let prayer { try PrayerSchema.check(flags.contains(prayer), "A prayed record's parent prayer is missing") }
                    if let person { _ = try PrayerSchema.personUID(person) }
                    try StudyActions.checkPrayerDay(r["on"] as? String ?? "")
                    try PrayerSchema.check(["tapped", "imported"].contains(r["evidence"] as? String ?? "imported"), "A prayed record's evidence is invalid")
                case "hands":
                    try StudyActions.checkPrayerDay(r["on"] as? String ?? "")
                    try PrayerSchema.check((r["candidate_uid"] as? String)?.isEmpty == false, "A saved hand needs its candidate identity")
                    let entries = try JSONDecoder().decode([HandEntry].self, from: Data((r["entries_json"] as? String ?? "[]").utf8))
                    var targets = Set<String>()
                    for entry in entries {
                        try PrayerSchema.check(!entry.title.isEmpty && entry.title.count <= Prayers.bodyLimit, "A hand entry needs readable saved words")
                        if let uid = entry.prayerUID {
                            if uid.hasPrefix("person-card/") { _ = try PrayerSchema.personUID(String(uid.dropFirst("person-card/".count))) }
                            else { try PrayerSchema.check(flags.contains(uid), "A saved hand's prayer is missing") }
                            try PrayerSchema.check(targets.insert(uid).inserted, "A saved hand repeats a target")
                        }
                    }
                    guard let source = r["source"] as? String, ["dealt", "imported"].contains(source), (r["algorithm_version"] as? Int ?? 1) > 0 else { throw StudyActions.Problem.message("The hand's source or algorithm is unreadable") }
                    let raw = try JSONSerialization.jsonObject(with: Data((r["provenance_json"] as? String ?? "{}").utf8))
                    guard let provenance = raw as? [String: Any] else { throw StudyActions.Problem.message("Hand provenance must be a JSON object") }
                    try validateHandProvenance(provenance, entries: entries, prayerUIDs: flags)
                    if let zone = r["time_zone_id"] as? String {
                        guard let expected = PrayerDealer.boundaries(day: r["on"] as? String ?? "", timeZoneID: zone),
                              let start = WebImport.date(r["day_start"]), let end = WebImport.date(r["day_end"]),
                              abs(start.timeIntervalSince(expected.0)) < 1, abs(end.timeIntervalSince(expected.1)) < 1 else { throw StudyActions.Problem.message("The hand's day boundaries do not match its zone") }
                    } else { try PrayerSchema.check(WebImport.date(r["day_start"]) == nil && WebImport.date(r["day_end"]) == nil, "A hand boundary needs its known zone") }
                case "settings":
                    if let manifest = r["setup_manifest_json"] as? String, !manifest.isEmpty {
                        let p = try PrayerSchema.decode(PrayerSetupManifest.self, manifest)
                        try PrayerSchema.check(Set(p.requestUIDs).count == p.requestUIDs.count && Set(p.personUIDs).count == p.personUIDs.count, "Setup identities repeat")
                        for uid in p.personUIDs { _ = try PrayerSchema.personUID(uid) }
                        try PrayerSchema.check(Set(p.requestUIDs).isSubset(of: flags), "A shared setup's prayer identity is missing")
                    }
                    try PrayerSchema.check(id == PrayerSettings.singletonUID && TimeZone(identifier: r["time_zone_id"] as? String ?? "UTC") != nil && (1...100).contains(r["quota"] as? Int ?? 5) && (1...100).contains(r["per_category"] as? Int ?? 1), "Prayer settings have an invalid zone or limit")
                case "import_items":
                    let path = r["source_path"] as? String ?? "", hash = r["content_hash"] as? String ?? ""
                    try PrayerSchema.check(!path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..") && (r["fragment_key"] as? String)?.isEmpty == false && hash.count == 64 && hash.allSatisfy { "0123456789abcdef".contains($0) } && (r["record_uid"] as? String)?.isEmpty == false, "An import receipt needs its relative source, fragment, SHA-256 hash and record")
                default: break
                }
            }
        }
        for (id, entry) in graph {
            var path = Set<String>()
            func visit(_ uid: String) throws {
                guard path.insert(uid).inserted else { throw StudyActions.Problem.message("A prayer revision graph contains a cycle") }
                guard let row = graph[uid], row.0 == entry.0 else { throw StudyActions.Problem.message("A prayer revision base is missing or belongs to another prayer") }
                for parent in (row.1.map { [$0] } ?? []) + row.2 { try visit(parent) }
                path.remove(uid)
            }
            try visit(id)
        }
        for row in try rows("import_items") {
            if let revision = row["last_imported_revision_uid"] as? String { try PrayerSchema.check(graph[revision] != nil, "An import receipt's revision is missing") }
        }
        for flag in try actions.prayerRead(QuestionFlag.self) where flags.contains(flag.uid) {
            try PrayerSchema.day(flag.prayerAnsweredOn)
            if let uid = flag.answerNoteUID { try PrayerSchema.check(notes.contains(uid), "A prayer's answer note is missing") }
            try PrayerSchema.check(Prayers.states.contains(flag.prayerState), "A prayer flag has an invalid state")
        }
    }
}

extension Prayers {
    /// {} is the documented legacy/dealt absence of provenance. Known import provenance is
    /// fully typed; additional future metadata is kept verbatim, never flattened.
    static func validateHandProvenance(_ p: [String: Any], entries: [HandEntry], prayerUIDs: Set<String>) throws {
        if p.isEmpty { return }
        guard let version = p["version"] as? Int, version == 1,
              let raw = p["rawEntries"] as? [[String: Any]], let blocks = p["blocks"] as? [[String: Any]], !blocks.isEmpty else {
            throw StudyActions.Problem.message("The hand's provenance version or lists are unreadable")
        }
        func positive(_ raw: Any?) -> Int? {
            guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue), n.intValue > 0 else { return nil }
            return n.intValue
        }
        func relative(_ value: String) -> Bool { !value.isEmpty && !value.hasPrefix("/") && !value.split(separator: "/").contains("..") }
        var blockIDs = Set<String>()
        for block in blocks {
            guard let path = block["sourcePath"] as? String, relative(path), let number = positive(block["block"]), block["text"] is String,
                  blockIDs.insert(path.precomposedStringWithCanonicalMapping + "/" + String(number)).inserted else { throw StudyActions.Problem.message("A provenance block has invalid source/fence fields") }
        }
        var dedup: [HandEntry] = [], seen = Set<String>()
        for row in raw {
            guard let title = row["label"] as? String, !title.isEmpty,
                  let path = row["sourcePath"] as? String, relative(path), row["folder"] is String,
                  let block = positive(row["block"]), positive(row["list"]) != nil, positive(row["position"]) != nil,
                  blockIDs.contains(path.precomposedStringWithCanonicalMapping + "/" + String(block)),
                  row["prayerUID"] is String || row["prayerUID"] is NSNull else { throw StudyActions.Problem.message("A provenance entry has invalid source, position or target fields") }
            let uid = row["prayerUID"] as? String
            if let uid { try PrayerSchema.check(prayerUIDs.contains(uid), "A provenance prayer is missing") }
            let key = uid.map { "uid/" + $0.precomposedStringWithCanonicalMapping } ?? "label/" + title.precomposedStringWithCanonicalMapping
            if seen.insert(key).inserted { dedup.append(HandEntry(prayerUID: uid, title: title)) }
        }
        let normalized = { (a: HandEntry) in HandEntry(prayerUID: a.prayerUID?.precomposedStringWithCanonicalMapping, title: a.title.precomposedStringWithCanonicalMapping) }
        try PrayerSchema.check(dedup.map(normalized) == entries.map(normalized), "Hand entries do not match first occurrences in original provenance")
    }
}
