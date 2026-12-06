import Foundation
import SwiftData
import CryptoKit

/// Typed payloads for the append-only schema. Missing optional fields decode older backups.
enum PrayerSchema {
    struct Metadata: Codable, Equatable {
        var subjectKind: String; var personUID: String?; var personName: String
        var requestedByUID: String?; var requestedByName: String; var topicName: String
        var prayOnKind: String; var prayOnValue: String
        var category: String; var priority: String; var dailyEnabled: Bool; var isMonument: Bool
    }
    struct Answer: Codable, Equatable { var prayerUID: String; var on: String?; var text: String; var noteUID: String? }
    struct State: Codable, Equatable { var state: String; var on: String?; var explanation: String = ""; var answerEpisodeUID: String?; var resumeOn: String? }
    struct EventStatus: Codable, Equatable { var cancelled: Bool; var reason: String = ""; var correctedTo: String? }
    struct Development: Codable, Equatable { var on: String; var text: String; var removed: Bool = false }
    struct PersonCard: Codable, Equatable { var personUID: String; var name: String; var dailyEnabled: Bool = false; var category: String = "personal"; var priority: String = "normal"; var removed: Bool = false }
    struct Addition: Codable, Equatable { var on: String; var prayerUID: String?; var personUID: String?; var title: String; var removed: Bool = false }
    struct Schedule: Codable, Equatable {
        var weekdays: [Int] = []
        var everyDays: Int?; var startsOn: String?; var endsOn: String?
        var dailyFrom: String?; var dailyThrough: String?
        func pinned(on day: String, weekday: Int) -> Bool {
            guard startsOn.map({ day >= $0 }) ?? true, endsOn.map({ day <= $0 }) ?? true else { return false }
            if let from = dailyFrom, let through = dailyThrough, from <= day && day <= through { return true }
            if weekdays.contains(weekday) { return true }
            if let everyDays, let startsOn, let delta = PrayerDealer.days(from: startsOn, to: day) { return delta >= 0 && delta % everyDays == 0 }
            return false
        }
    }
    struct NamedView: Codable, Equatable { var name: String; var definition: [String: String]; var removed: Bool = false }
    struct Permission: Codable, Equatable { var audience: String; var wording: String; var on: String; var expiresOn: String?; var revoked: Bool = false }
    struct Alias: Codable, Equatable { var handUID: String; var index: Int; var originalTitle: String; var prayerUID: String; var removed: Bool = false }
    struct Passage: Codable, Equatable { var resource: String = StudyBible.id; var book: String; var chapter: Int; var start: Int; var end: Int; var sourceHash: String; var removed: Bool = false }
    struct Redirect: Codable, Equatable { var destinationUID: String; var manifest: [String: [String]]; var reason: String; var removed: Bool = false }
    struct WritingDraft: Codable, Equatable { var kind: String; var writing: String; var observedBaseUID: String?; var sourceUID: String?; var disposition: String = "pending" }
    struct Boundary: Codable, Equatable { var personUID: String?; var statement: String; var on: String; var expiresOn: String?; var kinds: [String]; var removed: Bool = false }
    struct SharedReading: Codable, Equatable { var agreementUID: String; var personUIDs: [String]; var passage: Passage; var writing: String; var nextMeetingURL: String?; var removed: Bool = false }
    struct Reminder: Codable, Equatable { var enabled: Bool = false; var ownerDeviceID: String?; var hour: Int = 9; var minute: Int = 0; var maximum: Int = 3; var leadDays: Int = 0; var selectedAnniversaryUIDs: [String] = [] }

    static func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
    static func personUID(_ value: String) throws -> String {
        guard value.count == 36, let uuid = UUID(uuidString: value), uuid.uuidString.lowercased() == value.lowercased() else {
            throw StudyActions.Problem.message("A linked person needs a canonical UUID")
        }
        return uuid.uuidString.lowercased()
    }
    static func check(_ condition: Bool, _ message: String) throws { if !condition { throw StudyActions.Problem.message(message) } }
    @MainActor static func day(_ value: String?) throws { if let value { try StudyActions.checkPrayerDay(value) } }
    static func writing(_ value: String, empty: Bool = true) throws {
        try check(value.count <= Prayers.bodyLimit && (empty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty), "Keep prayer writing within 100,000 characters")
    }
    static func passage(_ p: Passage) throws {
        try check(p.resource == StudyBible.id && !p.book.isEmpty && p.chapter > 0 && p.start > 0 && p.end >= p.start && !p.sourceHash.isEmpty, "Choose a validated Scripture passage")
    }

    @MainActor static func validate<T: PrayerVersionRecord>(_ type: T.Type, _ json: String) throws {
        try check(json.utf8.count <= 2_000_000, "This prayer record is too large")
        switch type {
        case is PrayerMetadataVersion.Type:
            _ = try decode(Metadata.self, json) // Historical raw tuples may need repair; preserve them.
        case is PrayerAnswerEpisode.Type, is PrayerAnswerRevision.Type:
            let p = try decode(Answer.self, json); try check(!p.prayerUID.isEmpty, "An answer needs its prayer"); try day(p.on); try writing(p.text)
        case is PrayerStateChange.Type:
            let p = try decode(State.self, json); try check(["active", "resting", "answered", "situation-changed", "no-longer-current"].contains(p.state), "Choose a prayer state"); try day(p.on); try day(p.resumeOn); try writing(p.explanation)
        case is PrayerEventChange.Type:
            let p = try decode(EventStatus.self, json); try writing(p.reason); try day(p.correctedTo)
        case is PrayerUpdateAmendment.Type:
            let p = try decode(Development.self, json); try day(p.on); try writing(p.text, empty: false)
        case is PrayerPersonCard.Type:
            let p = try decode(PersonCard.self, json); try check(try personUID(p.personUID) == p.personUID, "Use the canonical person ID"); try check(PrayerRoute.name(p.name) != nil && Prayers.categories.contains(p.category) && Prayers.priorities.contains(p.priority), "Choose a name, category and priority")
        case is PrayerSessionAddition.Type:
            let p = try decode(Addition.self, json); try day(p.on); try check((p.prayerUID == nil) != (p.personUID == nil) && !p.title.isEmpty && p.title.count <= 300, "A session addition needs one target and a title"); if let uid = p.personUID { _ = try personUID(uid) }
        case is PrayerSchedule.Type:
            let p = try decode(Schedule.self, json); try check(Set(p.weekdays).count == p.weekdays.count && p.weekdays.allSatisfy { (1...7).contains($0) }, "Choose named weekdays"); try check(p.everyDays.map { (1...3660).contains($0) } ?? true, "Choose a recurrence between 1 and 3660 days"); for d in [p.startsOn, p.endsOn, p.dailyFrom, p.dailyThrough] { try day(d) }; try check(p.everyDays == nil || p.startsOn != nil, "A recurrence needs its first day"); try check((p.dailyFrom == nil) == (p.dailyThrough == nil), "A daily period needs both days"); try check(p.startsOn == nil || p.endsOn == nil || p.startsOn! <= p.endsOn!, "The schedule's end precedes its start"); try check(p.dailyFrom == nil || p.dailyFrom! <= p.dailyThrough!, "The daily period's end precedes its start")
        case is PrayerNamedView.Type:
            let p = try decode(NamedView.self, json); try check(!p.name.isEmpty && p.name.count <= 100 && Set(p.definition.keys).isSubset(of: ["query", "status", "category", "priority", "personUID", "schedule", "source", "sort", "group"]), "Choose a name and supported prayer filters"); if let uid = p.definition["personUID"] { _ = try personUID(uid) }
        case is PrayerSharingPermission.Type:
            let p = try decode(Permission.self, json); try check(!p.audience.isEmpty && p.audience.count <= 300, "Name the permitted audience"); try day(p.on); try day(p.expiresOn); try writing(p.wording)
        case is PrayerHandAlias.Type:
            let p = try decode(Alias.self, json); try check(!p.handUID.isEmpty && p.index >= 0 && !p.prayerUID.isEmpty && !p.originalTitle.isEmpty, "Choose the original hand entry and a prayer")
        case is PrayerPassageAttachment.Type: try passage(decode(Passage.self, json))
        case is PrayerRequestRedirect.Type:
            let p = try decode(Redirect.self, json); try check(!p.destinationUID.isEmpty && !p.manifest.isEmpty, "A merge needs its destination and exact manifest"); try writing(p.reason)
        case is PrayerWritingDraft.Type:
            let p = try decode(WritingDraft.self, json); try check(["request", "update", "answer", "sunday", "review"].contains(p.kind) && ["pending", "applied", "dismissed"].contains(p.disposition), "Choose a draft kind and disposition"); try check(p.writing.utf8.count <= 1_900_000, "This draft is too large; keep its local recovery and shorten the review before syncing")
        case is PrayerDisclosureBoundary.Type:
            let p = try decode(Boundary.self, json); if let uid = p.personUID { _ = try personUID(uid) }; try day(p.on); try day(p.expiresOn); try writing(p.statement, empty: false); try check(!p.kinds.isEmpty && Set(p.kinds).isSubset(of: ["sharing", "invitation", "text-discussion", "contact"]), "Choose disclosure or contact boundaries")
        case is PrayerSharedReading.Type:
            let p = try decode(SharedReading.self, json); try check(!p.agreementUID.isEmpty && !p.personUIDs.isEmpty, "Use the People agreement and participants"); for uid in p.personUIDs { _ = try personUID(uid) }; try passage(p.passage); try writing(p.writing); if let url = p.nextMeetingURL { try check(URL(string: url)?.scheme == "slots", "Use a People meeting link") }
        case is PrayerReminderPolicy.Type:
            let p = try decode(Reminder.self, json); try check((0...23).contains(p.hour) && (0...59).contains(p.minute) && (1...10).contains(p.maximum) && (0...365).contains(p.leadDays) && (!p.enabled || p.ownerDeviceID?.isEmpty == false), "Choose one owner device and a bounded reminder digest")
        default: throw StudyActions.Problem.message("Unknown prayer schema record")
        }
    }
}

extension StudyActions {
    /// Refuse an action while someone else's unsaved edits exist, before changing anything.
    /// Nested prayer actions share this boundary. A failed attempt leaves no later-save mutation.
    private static var prayerDepth: [ObjectIdentifier: Int] = [:]
    var isInPrayerTransaction: Bool { Self.prayerDepth[ObjectIdentifier(context), default: 0] > 0 }
    func prayerTransaction<T>(preservingMetadata: Bool = true, _ action: () throws -> T) throws -> T {
        try requireHistoryNow()

        let key = ObjectIdentifier(context), depth = Self.prayerDepth[key, default: 0]
        if depth == 0 { try prayerFetchCheck?(); Self.prayerReadFailures.removeValue(forKey: key); guard !context.hasChanges else { throw Problem.message("Save or cancel the pending study edit before changing prayer") } }
        let metadataBefore = depth == 0 && preservingMetadata ? try prayerMetadataSnapshot() : [:]
        Self.prayerDepth[key] = depth + 1
        defer { if depth == 0 { Self.prayerDepth.removeValue(forKey: key) } else { Self.prayerDepth[key] = depth } }
        do {
            let result = try action()
            if let failure = Self.prayerReadFailures[key] { throw failure }
            if depth == 0 && context.hasChanges {
                if preservingMetadata { try rememberPrayerMetadataChanges(metadataBefore) }
                try commitPrayerChanges()
            }
            return result
        } catch { if depth == 0 { context.rollback() }; throw error }
    }
    static var prayerReadFailures: [ObjectIdentifier: Error] = [:]
    private func commitPrayerChanges() throws {
        try requireHistoryNow()
         if let prayerSave { try prayerSave(context) } else { try context.save() } }
    func savePrayerChanges() throws {
        try requireHistoryNow()

        if let failure = Self.prayerReadFailures[ObjectIdentifier(context)] { throw failure }
        if Self.prayerDepth[ObjectIdentifier(context), default: 0] == 0 { try commitPrayerChanges() }
    }
    func prayerRead<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>? = nil) throws -> [T] {
        if let prayerFetchCheck { try prayerFetchCheck() }
        return try context.fetch(FetchDescriptor<T>(predicate: predicate))
    }
    /// Preflight everything that the existing mixed note adapter reads. Never turn a failed
    /// prerequisite read into empty input for a saved hand.
    func checkPrayerReads(includeEvents: Bool = true) throws {
        for row in try prayerRead(PrayerDetails.self) { try Prayers.validateAtomicValues(row) }
        _ = try prayerRead(PrayerRevision.self)
        if includeEvents { _ = try prayerRead(PrayerEvent.self) }
        _ = try prayerRead(PrayerHand.self)
        _ = try prayerRead(PrayerUpdate.self); _ = try prayerRead(PrayerSettings.self)
        _ = try prayerRead(QuestionFlag.self); _ = try prayerRead(Note.self); _ = try prayerRead(NoteRevision.self)
    }
    func prayerVersions<T: PrayerVersionRecord>(_ type: T.Type, targetUID: String? = nil) throws -> [T] {
        let all: [T]
        // Filtered in memory, never by `#Predicate<T>`: a predicate on a protocol requirement
        // (`targetUID`, `uid`) inside a generic, once Release specializes it, names the protocol's
        // getter, and SwiftData stops the app ("Couldn't find \PrayerReminderPolicy.<computed …>").
        // 0.69.0 (74) quit at every launch that way on 2026-10-13 (refreshPrayerReminders).
        if let targetUID { all = try prayerRead(type).filter { $0.targetUID == targetUID } }
        else { all = try prayerRead(type) }
        return Dictionary(all.map { ($0.uid, $0) }, uniquingKeysWith: { a, b in
            (a.updatedAt, a.payloadJSON) >= (b.updatedAt, b.payloadJSON) ? a : b
        }).values.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }
    static func prayerVersionHeads<T: PrayerVersionRecord>(_ rows: [T]) throws -> [T] {
        var replaced = Set(rows.compactMap(\.baseUID))
        for row in rows { replaced.formUnion(try PrayerSchema.decode([String].self, row.mergeUIDsJSON)) }
        return rows.filter { !replaced.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }
    func prayerVersionHeads<T: PrayerVersionRecord>(_ type: T.Type, targetUID: String) throws -> [T] {
        try Self.prayerVersionHeads(prayerVersions(type, targetUID: targetUID))
    }
    /// Caller names the version actually seen. A stale base appends a competing head; only
    /// explicit resolving closes it. A nil base is allowed solely for a new logical record.
    @discardableResult func savePrayerVersion<T: PrayerVersionRecord, P: Encodable>(_ type: T.Type, targetUID: String,
                    payload: P, from baseUID: String?, resolving: [String] = [], uid: String = UUID().uuidString.lowercased(), at: Date = .now) throws -> T {
        try requireHistoryNow()

        return try prayerTransaction {
            let json = try PrayerSchema.json(payload); try PrayerSchema.validate(type, json)
            try validatePrayerVersionTarget(type, targetUID: targetUID, json: json)
            try PrayerSchema.check(!targetUID.isEmpty && !uid.isEmpty, "A prayer version needs its IDs")
            let all = try prayerVersions(type, targetUID: targetUID), have = Set(all.map(\.uid))
            try PrayerSchema.check(baseUID.map(have.contains) ?? all.isEmpty, "Name the observed base version; compare the saved writing first")
            try PrayerSchema.check(resolving.allSatisfy(have.contains), "Resolve only versions of this record")
            if let existing = try prayerRead(type).first(where: { $0.uid == uid }) {  // not #Predicate<T>: see prayerVersions
                try PrayerSchema.check(existing.targetUID == targetUID && existing.payloadJSON == json && existing.baseUID == baseUID, "That version ID already has different writing")
                return existing
            }
            let row = T(uid: uid, targetUID: targetUID, baseUID: baseUID, payloadJSON: json, at: at)
            row.mergeUIDsJSON = try PrayerSchema.json(resolving)
            context.insert(row); log("prayer-version", targetUID, String(describing: type))
            try savePrayerChanges(); return row
        }
    }

    /// Source snapshots are retained unchanged by answer edits and reopen. Older mutable
    /// answers acquire a deterministic legacy episode on their first explicit change.
    @discardableResult func preservePrayerAnswer(_ flag: QuestionFlag) throws -> PrayerAnswerEpisode? {
        try requireHistoryNow()

        let all = try prayerVersions(PrayerAnswerEpisode.self, targetUID: flag.uid)
        if let latest = all.first { return latest }
        guard Prayers.isAnswered(flag), !flag.answer.isEmpty || flag.prayerAnsweredOn != nil || flag.answeredAt != nil || prayerDetails(flag.uid)?.isMonument == true else { return nil }
        let payload = PrayerSchema.Answer(prayerUID: flag.uid, on: flag.prayerAnsweredOn, text: flag.answer, noteUID: flag.answerNoteUID)
        let row = PrayerAnswerEpisode(uid: "legacy-answer/" + flag.uid, targetUID: flag.uid, payloadJSON: try PrayerSchema.json(payload), at: flag.answeredAt ?? flag.createdAt)
        context.insert(row); return row
    }
    func prayerAnswerEpisodes(_ prayerUID: String) throws -> [PrayerAnswerEpisode] { try prayerVersions(PrayerAnswerEpisode.self, targetUID: prayerUID) }
    @discardableResult func editPrayerAnswer(episodeUID: String, on: String?, text: String, noteUID: String? = nil,
                                           from baseUID: String, resolving: [String] = [], uid: String = UUID().uuidString.lowercased()) throws -> PrayerAnswerRevision {
        try requireHistoryNow()

        return try prayerTransaction {
            guard let episode = try prayerRead(PrayerAnswerEpisode.self).first(where: { $0.uid == episodeUID }) else { throw Problem.message("That answer episode is not here yet") }
            let source = try PrayerSchema.decode(PrayerSchema.Answer.self, episode.payloadJSON)
            try checkAnswer(text: text, noteUID: .some(noteUID))
            try PrayerSchema.check(!uid.isEmpty && uid != baseUID, "Give a new nonempty answer version ID")
            let p = PrayerSchema.Answer(prayerUID: source.prayerUID, on: on, text: text, noteUID: noteUID)
            let json = try PrayerSchema.json(p)
            if let old = try prayerVersions(PrayerAnswerRevision.self).first(where: { $0.uid == uid }) {
                try PrayerSchema.check(old.targetUID == episodeUID && old.baseUID == baseUID && old.payloadJSON == json && Set(try PrayerSchema.decode([String].self, old.mergeUIDsJSON)) == Set(resolving), "That answer version ID already has different writing")
                return old
            }
            var revisions = try prayerVersions(PrayerAnswerRevision.self, targetUID: episodeUID)
            if revisions.isEmpty {
                let initial = PrayerAnswerRevision(uid: episode.uid, targetUID: episode.uid, payloadJSON: episode.payloadJSON, at: episode.createdAt)
                context.insert(initial); revisions = [initial]
            }
            try PrayerSchema.check(revisions.contains { $0.uid == baseUID }, "Name the answer version you read")
            try PrayerSchema.validate(PrayerAnswerRevision.self, PrayerSchema.json(p))
            let r = PrayerAnswerRevision(uid: uid, targetUID: episodeUID, baseUID: baseUID, payloadJSON: json)
            r.mergeUIDsJSON = try PrayerSchema.json(resolving)
            try PrayerSchema.check(resolving.allSatisfy { id in revisions.contains { $0.uid == id } }, "Resolve only this answer's versions")
            context.insert(r)
            if let flag = questionFlag(source.prayerUID), flag.prayerState == "answered",
               try prayerAnswerEpisodes(source.prayerUID).first?.uid == episodeUID {
                flag.answer = text; flag.answerNoteUID = noteUID; flag.prayerAnsweredOn = on; advanceFlag(flag)
            }
            log("prayer-answer-edited", source.prayerUID, episodeUID); try savePrayerChanges(); return r
        }
    }
    func appendPrayerState(_ flag: QuestionFlag, state: String, on: String? = nil, explanation: String = "", episodeUID: String? = nil, resumeOn: String? = nil) throws {
        try requireHistoryNow()

        let versions = try prayerVersions(PrayerStateChange.self, targetUID: flag.uid)
        let p = PrayerSchema.State(state: state, on: on, explanation: explanation, answerEpisodeUID: episodeUID, resumeOn: resumeOn)
        let json = try PrayerSchema.json(p); try PrayerSchema.validate(PrayerStateChange.self, json)
        context.insert(PrayerStateChange(targetUID: flag.uid, baseUID: try Self.prayerVersionHeads(versions).first?.uid, payloadJSON: json))
    }
    func prayerState(_ uid: String) throws -> PrayerSchema.State? {
        try prayerVersionHeads(PrayerStateChange.self, targetUID: uid).first.map { try PrayerSchema.decode(PrayerSchema.State.self, $0.payloadJSON) }
    }
    func endPrayer(_ item: PrayerItem, disposition: String, on: String, explanation: String = "") throws {
        try requireHistoryNow()

        try prayerTransaction {
            try PrayerSchema.check(["situation-changed", "no-longer-current"].contains(disposition), "Choose Situation changed or No longer current")
            guard !item.isRemoved else { throw Problem.message("Restore the prayer first") }
            let flag = try materializePrayer(item); _ = try preservePrayerAnswer(flag)
            try appendPrayerState(flag, state: disposition, on: on, explanation: explanation)
            flag.prayerState = disposition; flag.answeredAt = nil; flag.prayerAnsweredOn = nil; advanceFlag(flag)
            log("prayer-ended", flag.uid, disposition); try savePrayerChanges()
        }
    }
    func restPrayer(_ item: PrayerItem, until day: String) throws {
        try requireHistoryNow()

        try prayerTransaction {
            try Self.checkPrayerDay(day); guard !item.isRemoved && !item.isAnswered else { throw Problem.message("Only an active prayer can rest") }
            let flag = try materializePrayer(item); try appendPrayerState(flag, state: "resting", resumeOn: day)
            flag.prayerState = "resting"; advanceFlag(flag); log("prayer-resting-until", flag.uid, day); try savePrayerChanges()
        }
    }
    func prayerEligible(_ item: PrayerItem, on day: String) throws -> Bool {
        guard try canonicalPrayerUID(item.id) == item.id else { return false }
        guard !item.isRemoved && !item.isAnswered && !["situation-changed", "no-longer-current"].contains(item.historyState ?? item.flag?.prayerState ?? "") else { return false }
        if item.isResting { return try prayerState(item.id)?.resumeOn.map { $0 <= day } ?? false }
        return true
    }
    @discardableResult func continueInThanksgiving(_ item: PrayerItem, request: Prayers.Request) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            guard item.isAnswered, !item.isRemoved else { throw Problem.message("Choose an answered prayer") }
            let flag = try addPrayer(request)
            let json = try PrayerSchema.json(["sourcePrayerUID": item.id, "kind": "thanksgiving"])
            // An immutable attachment records the source without rewriting the answer.
            let details = try prayerRead(PrayerDetails.self).first { $0.uid == flag.uid }
            details?.thanksgivingSourceUID = item.id
            log("prayer-thanksgiving", flag.uid, json); try savePrayerChanges(); return flag
        }
    }
    @discardableResult func setPersonPrayerCard(_ p: PrayerSchema.PersonCard, from baseUID: String? = nil, resolving: [String] = [], uid: String = UUID().uuidString.lowercased()) throws -> PrayerPersonCard {
        try requireHistoryNow()

        return try savePrayerVersion(PrayerPersonCard.self, targetUID: PrayerSchema.personUID(p.personUID), payload: p, from: baseUID, resolving: resolving, uid: uid)
    }
    func personPrayerHistory(_ personUID: String) throws -> [Prayers.Event] {
        let uid = try PrayerSchema.personUID(personUID)
        return try resolvedPrayerEvents().filter { $0.personUID == uid }
    }
    @discardableResult func addToPrayerSession(_ p: PrayerSchema.Addition, from baseUID: String? = nil, resolving: [String] = [], uid: String = UUID().uuidString.lowercased()) throws -> PrayerSessionAddition {
        try requireHistoryNow()

        return try prayerTransaction {
            if let target = p.prayerUID {
                guard let item = prayer(target), !item.isRemoved else { throw Problem.message("Choose a live prayer") }
                _ = try materializePrayer(item)
            }
            return try savePrayerVersion(PrayerSessionAddition.self, targetUID: p.on + "/" + (p.prayerUID ?? p.personUID ?? ""), payload: p, from: baseUID, resolving: resolving, uid: uid)
        }
    }
    @discardableResult func setPrayerSchedule(_ prayerUID: String, _ p: PrayerSchema.Schedule, from baseUID: String?, resolving: [String] = [], uid: String = UUID().uuidString.lowercased()) throws -> PrayerSchedule {
        try requireHistoryNow()

        return try prayerTransaction {
            guard let item = prayer(prayerUID), !item.isRemoved else { throw Problem.message("Choose a live prayer") }
            _ = try materializePrayer(item)
            let hasDays = !p.weekdays.isEmpty || p.everyDays != nil || p.dailyFrom != nil
            if hasDays && item.details?.dailyEnabled != true { _ = try addToDailyPrayers(item) }
            return try savePrayerVersion(PrayerSchedule.self, targetUID: prayerUID, payload: p, from: baseUID, resolving: resolving, uid: uid)
        }
    }
    @discardableResult func amendPrayerUpdate(_ updateUID: String, _ p: PrayerSchema.Development, from baseUID: String?, resolving: [String] = [], uid: String = UUID().uuidString.lowercased()) throws -> PrayerUpdateAmendment {
        try requireHistoryNow()

        guard try prayerRead(PrayerUpdate.self).contains(where: { $0.uid == updateUID }) else { throw Problem.message("The original update is not here") }
        return try savePrayerVersion(PrayerUpdateAmendment.self, targetUID: updateUID, payload: p, from: baseUID, resolving: resolving, uid: uid)
    }
    @discardableResult func savePrayerView(uid: String, _ p: PrayerSchema.NamedView, from baseUID: String?, resolving: [String] = [], versionUID: String = UUID().uuidString.lowercased()) throws -> PrayerNamedView {
        try requireHistoryNow()

        return try savePrayerVersion(PrayerNamedView.self, targetUID: uid, payload: p, from: baseUID, resolving: resolving, uid: versionUID)
    }
    @discardableResult func setPrayerSharingPermission(_ prayerUID: String, _ p: PrayerSchema.Permission, from baseUID: String?, resolving: [String] = []) throws -> PrayerSharingPermission {
        try requireHistoryNow()

        guard prayer(prayerUID) != nil else { throw Problem.message("Choose a prayer") }
        return try savePrayerVersion(PrayerSharingPermission.self, targetUID: prayerUID, payload: p, from: baseUID, resolving: resolving)
    }
    func maySharePrayer(_ prayerUID: String, audience: String, on day: String, overriding: Set<String> = []) throws -> Bool {
        try requireHistoryNow()

        try Self.checkPrayerDay(day)
        let permissions = try prayerVersionHeads(PrayerSharingPermission.self, targetUID: prayerUID)
        guard permissions.count == 1, let row = permissions.first, row.removedAt == nil else { return false }
        try PrayerSchema.validate(PrayerSharingPermission.self, row.payloadJSON)
        let p = try PrayerSchema.decode(PrayerSchema.Permission.self, row.payloadJSON)
        guard !p.revoked && p.audience == audience && p.on <= day && (p.expiresOn.map { day <= $0 } ?? true) else { return false }
        let flags = Questions.resolvedFlags(try prayerRead(QuestionFlag.self, #Predicate { $0.uid == prayerUID }))
        guard let flag = flags.first, flag.purposeKind == .prayer, flag.removedAt == nil else { return false }
        let copies = try prayerRead(PrayerDetails.self, #Predicate { $0.uid == prayerUID })
        for copy in copies {
            try Prayers.validateAtomicValues(copy)
            if copy.associationJSON.isEmpty {
                try PrayerSchema.check(Prayers.subjects.contains(copy.subjectKind), "The saved person association cannot be read")
                if let uid = copy.personUID { _ = try PrayerSchema.personUID(uid) }
            }
        }
        let details = Prayers.details(copies)[prayerUID]
        guard flag.kind != "request" || details != nil, details?.removedAt == nil else { return false }
        // The resolver lists distinct tuples, including the one uncontested value.
        guard (details?.associationConflicts.count ?? 0) <= 1 else { return false }
        if let details, details.subjectKind == "person" {
            try PrayerSchema.check(details.personUID != nil || !details.personName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "The saved person association cannot be read")
        }
        let boundaries = try activePrayerBoundaries(prayerUID: prayerUID, kind: "sharing", on: day)
        guard Set(boundaries.map(\.id)).isSubset(of: overriding) else { return false }
        return true // Still requires explicit selected-word/redaction review for each share.
    }
    @discardableResult func linkHistoricalPrayerEntry(_ p: PrayerSchema.Alias, from baseUID: String?, resolving: [String] = []) throws -> PrayerHandAlias {
        try requireHistoryNow()

        guard let hand = try prayerRead(PrayerHand.self).first(where: { $0.uid == p.handUID }) else { throw Problem.message("Choose a saved hand") }
        let entries = try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(hand.entriesJSON.utf8))
        guard entries.indices.contains(p.index), entries[p.index].title == p.originalTitle, prayer(p.prayerUID, includeRemoved: true) != nil else { throw Problem.message("Review the exact original label and its prayer") }
        return try savePrayerVersion(PrayerHandAlias.self, targetUID: p.handUID + "/" + String(p.index), payload: p, from: baseUID, resolving: resolving)
    }
    @discardableResult func attachPrayerPassage(_ prayerUID: String, _ p: PrayerSchema.Passage, library: Library, from baseUID: String? = nil) throws -> PrayerPassageAttachment {
        try requireHistoryNow()

        guard prayer(prayerUID) != nil, let chapter = library.chapter(p.book, p.chapter), chapter.sha256 == p.sourceHash else { throw Problem.message("Choose a current Scripture passage and prayer") }
        _ = try Self.anchor(in: chapter, start: p.start, end: p.end)
        return try savePrayerVersion(PrayerPassageAttachment.self, targetUID: prayerUID + "/" + p.book + "/" + String(p.chapter) + "/" + String(p.start) + "-" + String(p.end), payload: p, from: baseUID)
    }
    @discardableResult func savePrayerDraft(uid: String, _ p: PrayerSchema.WritingDraft, from baseUID: String?, resolving: [String] = [], versionUID: String = UUID().uuidString.lowercased()) throws -> PrayerWritingDraft {
        try requireHistoryNow()

        // A writing-only append cannot change request metadata. An enclosing apply transaction
        // still captures metadata when it also edits a request/association.
        return try prayerTransaction(preservingMetadata: false) {
            try savePrayerVersion(PrayerWritingDraft.self, targetUID: uid, payload: p, from: baseUID, resolving: resolving, uid: versionUID)
        }
    }
    @discardableResult func setPrayerBoundary(uid: String, _ p: PrayerSchema.Boundary, from baseUID: String?) throws -> PrayerDisclosureBoundary {
        try requireHistoryNow()

        return try savePrayerVersion(PrayerDisclosureBoundary.self, targetUID: uid, payload: p, from: baseUID)
    }
    @discardableResult func saveSharedReading(_ p: PrayerSchema.SharedReading, library: Library, from baseUID: String?) throws -> PrayerSharedReading {
        try requireHistoryNow()

        guard let chapter = library.chapter(p.passage.book, p.passage.chapter), chapter.sha256 == p.passage.sourceHash else { throw Problem.message("Choose the current shared passage") }
        _ = try Self.anchor(in: chapter, start: p.passage.start, end: p.passage.end)
        return try savePrayerVersion(PrayerSharedReading.self, targetUID: p.agreementUID, payload: p, from: baseUID)
    }
    @discardableResult func setPrayerReminderPolicy(_ p: PrayerSchema.Reminder, from baseUID: String?, resolving: [String] = []) throws -> PrayerReminderPolicy {
        try requireHistoryNow()

        return try savePrayerVersion(PrayerReminderPolicy.self, targetUID: "prayer-reminders", payload: p, from: baseUID, resolving: resolving)
    }
    func canonicalPrayerUID(_ uid: String) throws -> String {
        var result = uid, seen = Set<String>()
        while seen.insert(result).inserted {
            let heads = try prayerVersionHeads(PrayerRequestRedirect.self, targetUID: result)
            guard heads.count <= 1 else { throw Problem.message("Review conflicting prayer merges first") }
            guard let row = heads.first else { return result }
            let p = try PrayerSchema.decode(PrayerSchema.Redirect.self, row.payloadJSON)
            if p.removed { return result }; result = p.destinationUID
        }
        throw Problem.message("Prayer redirects form a cycle")
    }
    func prayerMergeManifest(_ sourceUID: String) throws -> [String: [String]] {
        var manifest: [String: [String]] = ["revisions": try prayerRead(PrayerRevision.self).filter { $0.prayerUID == sourceUID }.map(\.uid).sorted(),
         "updates": try prayerRead(PrayerUpdate.self).filter { $0.prayerUID == sourceUID }.map(\.uid).sorted(),
         "events": try prayerRead(PrayerEvent.self).filter { $0.prayerUID == sourceUID }.map(\.uid).sorted(),
         "hands": try prayerRead(PrayerHand.self).filter { hand in
             try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(hand.entriesJSON.utf8)).contains { $0.prayerUID == sourceUID }
         }.map(\.uid).sorted(),
         "answers": try prayerAnswerEpisodes(sourceUID).map(\.uid).sorted()]
        let updateUIDs = Set(manifest["updates"] ?? []), episodeUIDs = Set(manifest["answers"] ?? [])
        manifest["answer_revisions"] = try prayerRead(PrayerAnswerRevision.self).filter { episodeUIDs.contains($0.targetUID) }.map(\.uid).sorted()
        manifest["update_amendments"] = try prayerRead(PrayerUpdateAmendment.self).filter { updateUIDs.contains($0.targetUID) }.map(\.uid).sorted()
        manifest["states"] = try prayerRead(PrayerStateChange.self).filter { $0.targetUID == sourceUID }.map(\.uid).sorted()
        manifest["metadata"] = try prayerRead(PrayerMetadataVersion.self).filter { $0.targetUID == sourceUID }.map(\.uid).sorted()
        manifest["schedules"] = try prayerRead(PrayerSchedule.self).filter { $0.targetUID == sourceUID }.map(\.uid).sorted()
        manifest["permissions"] = try prayerRead(PrayerSharingPermission.self).filter { $0.targetUID == sourceUID }.map(\.uid).sorted()
        manifest["attachments"] = try prayerRead(PrayerPassageAttachment.self).filter { $0.targetUID.hasPrefix(sourceUID + "/") }.map(\.uid).sorted()
        manifest["hand_aliases"] = try prayerRead(PrayerHandAlias.self).filter { try PrayerSchema.decode(PrayerSchema.Alias.self, $0.payloadJSON).prayerUID == sourceUID }.map(\.uid).sorted()
        manifest["session_additions"] = try prayerRead(PrayerSessionAddition.self).filter { try PrayerSchema.decode(PrayerSchema.Addition.self, $0.payloadJSON).prayerUID == sourceUID }.map(\.uid).sorted()
        let eventKeys = Set(try prayerRead(PrayerEvent.self).filter { $0.prayerUID == sourceUID }.map { Self.prayerEventKey(prayerUID: $0.prayerUID, personUID: $0.personUID, on: $0.on) })
        manifest["event_changes"] = try prayerRead(PrayerEventChange.self).filter { eventKeys.contains($0.targetUID) }.map(\.uid).sorted()
        let relatedUIDs = Set(manifest.values.flatMap { $0 }).union([sourceUID])
        manifest["import_items"] = try prayerRead(PrayerImportItem.self).filter { relatedUIDs.contains($0.recordUID) }.map(\.uid).sorted()
        return manifest
    }
    @discardableResult func mergePrayers(sourceUID: String, destinationUID: String, reviewedManifest: [String: [String]], reason: String) throws -> PrayerRequestRedirect {
        try requireHistoryNow()

        return try prayerTransaction {
            guard sourceUID != destinationUID, prayer(sourceUID) != nil, prayer(destinationUID) != nil,
                  try canonicalPrayerUID(destinationUID) != sourceUID, try prayerMergeManifest(sourceUID) == reviewedManifest else { throw Problem.message("Review the current requests and exact merge manifest") }
            let p = PrayerSchema.Redirect(destinationUID: destinationUID, manifest: reviewedManifest, reason: reason)
            return try savePrayerVersion(PrayerRequestRedirect.self, targetUID: sourceUID, payload: p, from: nil)
        }
    }
    func resolvedPrayerEvents(on day: String? = nil) throws -> [Prayers.Event] {
        let rows: [PrayerEvent]
        if let day { rows = try prayerRead(PrayerEvent.self, #Predicate { $0.on == day }) }
        else { rows = try prayerRead(PrayerEvent.self) }
        return try Self.projectPrayerEvents(rows, changes: prayerVersions(PrayerEventChange.self))
    }
    /// The indexed ops preflight and its exact execution checks use the same append-only
    /// cancellation projection as the native screens, without refetching the whole graph.
    static func projectPrayerEvents(_ rows: [PrayerEvent], changes: [PrayerEventChange]) throws -> [Prayers.Event] {
        var events = Prayers.events(rows)
        let unique = Dictionary(changes.map { ($0.uid, $0) }, uniquingKeysWith: { a, b in
            (a.updatedAt, a.payloadJSON) >= (b.updatedAt, b.payloadJSON) ? a : b
        })
        let changes = Dictionary(grouping: unique.values, by: \.targetUID)
        for i in events.indices {
            let key = Self.prayerEventKey(prayerUID: events[i].prayerUID, personUID: events[i].personUID, on: events[i].on)
            if let rows = changes[key] {
                let heads = try Self.prayerVersionHeads(rows)
                // Any unresolved cancellation wins over unreviewed restoration.
                let cancelled = try heads.contains { try PrayerSchema.decode(PrayerSchema.EventStatus.self, $0.payloadJSON).cancelled }
                events[i].removedAt = cancelled ? heads.map(\.createdAt).max() : nil
            }
        }
        return events
    }
    static func prayerEventKey(prayerUID: String?, personUID: String?, on: String) -> String {
        (prayerUID == nil ? "person/" : "prayer/") + (prayerUID ?? personUID ?? "") + "/" + on
    }
    func correctPrayerEvent(_ event: Prayers.Event, to day: String, reason: String = "") throws {
        try requireHistoryNow()

        try prayerTransaction {
            try Self.checkPrayerDay(day)
            guard day != event.on else { return }
            let key = Self.prayerEventKey(prayerUID: event.prayerUID, personUID: event.personUID, on: event.on)
            guard try resolvedPrayerEvents().contains(where: { $0.isLive && Self.prayerEventKey(prayerUID: $0.prayerUID, personUID: $0.personUID, on: $0.on) == key }) else { throw Problem.message("Restore this cancelled prayed record before correcting its day") }
            let rows = try prayerVersionHeads(PrayerEventChange.self, targetUID: key)
            _ = try savePrayerVersion(PrayerEventChange.self, targetUID: key, payload: PrayerSchema.EventStatus(cancelled: true, reason: reason, correctedTo: day), from: rows.first?.uid, resolving: rows.dropFirst().map(\.uid))
            _ = try prayed(prayerUID: event.prayerUID, personUID: event.personUID, on: day, evidence: event.evidence)
        }
    }
}

extension StudyActions {
    @discardableResult func recordPrayerAnswer(_ source: QuestionFlag, text: String?, noteUID: String??,
                                              on: String??, at: Date?) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            let flag = flagForChange(source)
            guard flag.removedAt == nil, prayerDetails(flag.uid)?.removedAt == nil else { throw Problem.message("Restore the prayer before answering it") }
            try checkAnswer(text: text, noteUID: noteUID)
            let current = prayerWithHistory(PrayerItem(flag: flag, details: prayerDetails(flag.uid)))
            let wasAnswered = current.isAnswered
            let legacy = try preservePrayerAnswer(flag)
            let words = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? current.answer
            let answerNote = noteUID ?? current.answerNoteUID
            let day: String?
            if let on { day = on } else if wasAnswered { day = current.prayerAnsweredOn }
            else { day = try at.map { try prayerDay(at: $0).key } }
            try PrayerSchema.day(day)
            // An old Answered: source line can have no recorded story or episode yet.
            // Its first explicit story creates the episode; existing episodes still require
            // an observed-version edit, including deliberately empty/undated answers.
            if wasAnswered, legacy != nil {
                guard words == current.answer && answerNote == current.answerNoteUID && day == current.prayerAnsweredOn else {
                    throw Problem.message("Edit the answer episode from its observed version; reopening is not needed")
                }
                flag.answer = words; flag.answerNoteUID = answerNote; flag.prayerAnsweredOn = day; flag.prayerState = "answered"
                try savePrayerChanges(); return flag
            }
            let payload = PrayerSchema.Answer(prayerUID: flag.uid, on: day, text: words, noteUID: answerNote)
            let episode = PrayerAnswerEpisode(targetUID: flag.uid, payloadJSON: try PrayerSchema.json(payload), at: at ?? .now)
            context.insert(episode)
            try appendPrayerState(flag, state: "answered", on: day, episodeUID: episode.uid)
            flag.answer = words; flag.answerNoteUID = answerNote; flag.prayerState = "answered"
            flag.prayerAnsweredOn = day
            if !wasAnswered { flag.answeredAt = at }
            advanceFlag(flag)
            log("prayer-answered", flag.uid, episode.uid); try savePrayerChanges()
            _ = legacy
            return flag
        }
    }
    func reopenPrayerFlag(_ source: QuestionFlag) throws {
        try requireHistoryNow()

        try prayerTransaction {
            let flag = flagForChange(source)
            _ = try preservePrayerAnswer(flag)
            // Explicit conversion keeps the monument's immutable answer episodes while
            // enrolling the now-active request consistently with ordinary reopened requests.
            let uid = flag.uid
            for d in try prayerRead(PrayerDetails.self, #Predicate { $0.uid == uid }) where d.isMonument {
                d.isMonument = false
                d.fieldUpdatedAtJSON = Prayers.touching(d.fieldUpdatedAtJSON, fields: ["isMonument"], all: Prayers.detailFields, previous: d.updatedAt, at: .now)
                d.updatedAt = .now
            }
            try appendPrayerState(flag, state: "active")
            flag.prayerState = "active"; flag.answeredAt = nil; flag.prayerAnsweredOn = nil; advanceFlag(flag)
            log("prayer-reopened", flag.uid, flag.label); try savePrayerChanges()
        }
    }
    func confirmFirstPrayerDeal(at date: Date = .now) throws -> PrayerHand {
        try requireHistoryNow()

        return try prayerTransaction {
            try checkPrayerReads()
            let rows = try prayerRead(PrayerSettings.self)
            guard Prayers.settings(rows).setupConfirmed else { throw Problem.message("Confirm the shared prayer zone first") }
            let manifest = try PrayerSchema.json(PrayerSetupManifest(requestUIDs: Array(Set(try prayerRead(PrayerDetails.self).map(\.uid))).sorted(), personUIDs: Array(Set(try prayerRead(PrayerPersonCard.self).map(\.targetUID))).sorted()))
            for row in rows {
                row.setupManifestJSON = manifest
                row.fieldUpdatedAtJSON = Prayers.touching(row.fieldUpdatedAtJSON, fields: ["firstDealConfirmed", "setupManifestJSON"], all: Prayers.settingsFields, previous: row.updatedAt, at: date)
                row.firstDealConfirmed = true; row.updatedAt = date
            }
            return try ensurePrayerHand(at: date)
        }
    }
}


extension StudyActions {
    func prayerSessionAdditions(on day: String) throws -> [PrayerSchema.Addition] {
        try Self.checkPrayerDay(day)
        var result: [PrayerSchema.Addition] = []
        for rows in Dictionary(grouping: try prayerVersions(PrayerSessionAddition.self), by: \.targetUID).values {
            let heads = try Self.prayerVersionHeads(rows)
            // Conflicting edits/removals require review instead of silently resurfacing.
            guard heads.count == 1, let row = heads.first else { continue }
            let p = try PrayerSchema.decode(PrayerSchema.Addition.self, row.payloadJSON)
            if !p.removed && p.on == day { result.append(p) }
        }
        return result.sorted { ($0.title, $0.prayerUID ?? $0.personUID ?? "") < ($1.title, $1.prayerUID ?? $1.personUID ?? "") }
    }
    func prayerDevelopments(_ prayerUID: String, includeRemoved: Bool = false) throws -> [PrayerSchema.Development] {
        var result: [(String, PrayerSchema.Development)] = []
        for row in prayerUpdates(prayerUID, includeRemoved: true) {
            let heads = try prayerVersionHeads(PrayerUpdateAmendment.self, targetUID: row.uid)
            let p = try heads.first.map { try PrayerSchema.decode(PrayerSchema.Development.self, $0.payloadJSON) }
                ?? PrayerSchema.Development(on: row.on, text: row.text, removed: row.removedAt != nil)
            if includeRemoved || !p.removed { result.append((row.uid, p)) }
        }
        return result.sorted { ($0.1.on, $0.0) < ($1.1.on, $1.0) }.map { $0.1 }
    }
    /// Stable archive-backed local reads for WI. System/remote destinations start with no
    /// personal fields. Full local backups remain explicit, private recovery artifacts.
    func prayerSchemaRead(includePrivateWriting: Bool = true) throws -> [String: Any] {
        if !includePrivateWriting { return ["version": 1, "destination": "prayer"] }
        return try Prayers.exportRows(context)
    }
}

extension StudyActions {
    func projectPrayerHistory(_ original: PrayerItem, states: [PrayerStateChange], episodes: [PrayerAnswerEpisode],
                              answers: [String: [PrayerAnswerRevision]]) -> PrayerItem {
        var item = original
        do {
            let heads = try Self.prayerVersionHeads(states)
            let state = try heads.first.map { try PrayerSchema.decode(PrayerSchema.State.self, $0.payloadJSON) }
            item.historyState = state?.state
            item.historyConflicts = heads.count > 1 ? heads.map(\.uid) : []
            let episode = state?.answerEpisodeUID.flatMap { uid in episodes.first { $0.uid == uid } }
                ?? episodes.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }.first
            if let episode {
                let revisions = try Self.prayerVersionHeads(answers[episode.uid] ?? [])
                let json = revisions.first?.payloadJSON ?? episode.payloadJSON
                item.historyAnswer = try PrayerSchema.decode(PrayerSchema.Answer.self, json)
                if revisions.count > 1 { item.historyConflicts += revisions.map(\.uid) }
            }
        } catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error }
        return item
    }
    func prayerWithHistory(_ item: PrayerItem) -> PrayerItem {
        projectPrayerHistory(item, states: fetch(PrayerStateChange.self).filter { $0.targetUID == item.id },
                             episodes: fetch(PrayerAnswerEpisode.self).filter { $0.targetUID == item.id },
                             answers: Dictionary(grouping: fetch(PrayerAnswerRevision.self), by: \.targetUID))
    }
}


extension StudyActions {
    func prayerMetadataSnapshot() throws -> [ObjectIdentifier: (String, String, Date)] {
        var result: [ObjectIdentifier: (String, String, Date)] = [:]
        for row in try prayerRead(PrayerDetails.self) {
            result[ObjectIdentifier(row)] = (row.uid, try prayerMetadataJSON(row), row.updatedAt)
        }
        return result
    }
    private func prayerMetadataJSON(_ row: PrayerDetails) throws -> String {
        let association = Prayers.associationValue(row), schedule = Prayers.scheduleValue(row), requester = Prayers.requesterValue(row)
        return try PrayerSchema.json(PrayerSchema.Metadata(subjectKind: association.subjectKind, personUID: association.personUID, personName: association.personName,
            requestedByUID: requester.personUID, requestedByName: requester.name, topicName: row.topicName,
            prayOnKind: schedule.kind, prayOnValue: schedule.value, category: row.category, priority: row.priority,
            dailyEnabled: row.dailyEnabled, isMonument: row.isMonument))
    }
    /// Capture whole before/after tuples, including losing physical copies, before changing
    /// their caches. This retains association/schedule conflicts after an explicit correction.
    func rememberPrayerMetadataChanges(_ before: [ObjectIdentifier: (String, String, Date)]) throws {
        try requireHistoryNow()

        var have = Set(try prayerRead(PrayerMetadataVersion.self).map(\.uid))
        func id(_ uid: String, _ json: String) -> String {
            "metadata/" + uid + "/" + SHA256.hash(data: Data(json.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        for row in try prayerRead(PrayerDetails.self) {
            let json = try prayerMetadataJSON(row), old = before[ObjectIdentifier(row)]
            guard old?.1 != json else { continue }
            let baseUID: String?
            if let old {
                let seed = id(row.uid, old.1)
                if have.insert(seed).inserted { context.insert(PrayerMetadataVersion(uid: seed, targetUID: row.uid, payloadJSON: old.1, at: old.2)) }
                baseUID = seed
            } else { baseUID = nil }
            let next = id(row.uid, (baseUID ?? "initial") + "/" + json)
            if have.insert(next).inserted { context.insert(PrayerMetadataVersion(uid: next, targetUID: row.uid, baseUID: baseUID, payloadJSON: json, at: row.updatedAt)) }
        }
    }
}

extension StudyActions {
    struct PrayerUndoToken {
        var event: Prayers.Event
        var observedChangeUIDs: Set<String>
    }
    /// Offer immediate Undo only when this tap creates new live evidence. A repeated tap on
    /// an existing event must not offer to cancel that older evidence as its own change.
    func prayedWithUndo(prayerUID: String? = nil, personUID: String? = nil, on day: String) throws -> (PrayerEvent, PrayerUndoToken?) {
        try requireHistoryNow()

        return try prayerTransaction {
            let person = try personUID.map(PrayerSchema.personUID)
            let key = Self.prayerEventKey(prayerUID: prayerUID, personUID: person, on: day)
            let before = try resolvedPrayerEvents().contains { $0.isLive && Self.prayerEventKey(prayerUID: $0.prayerUID, personUID: $0.personUID, on: $0.on) == key }
            let row = try prayed(prayerUID: prayerUID, personUID: person, on: day)
            guard !before, let event = try resolvedPrayerEvents().first(where: { Self.prayerEventKey(prayerUID: $0.prayerUID, personUID: $0.personUID, on: $0.on) == key }) else { return (row, nil) }
            let heads = try prayerVersionHeads(PrayerEventChange.self, targetUID: key)
            return (row, PrayerUndoToken(event: event, observedChangeUIDs: Set(heads.map(\.uid))))
        }
    }
    func undoPrayerTap(_ token: PrayerUndoToken) throws {
        try requireHistoryNow()

        try prayerTransaction {
            let key = Self.prayerEventKey(prayerUID: token.event.prayerUID, personUID: token.event.personUID, on: token.event.on)
            let heads = try prayerVersionHeads(PrayerEventChange.self, targetUID: key)
            guard Set(heads.map(\.uid)) == token.observedChangeUIDs else { throw Problem.message("This prayed record changed; review it before cancelling") }
            try removePrayerEvent(token.event)
        }
    }
    /// The check beside a request (the Prayer page, Pray for). On records Prayed for the day,
    /// restoring that day's cancelled record rather than refusing, even when the cancellation has
    /// synced before its record; off cancels the day's live records (append-only, so Restore
    /// prayed record brings one back). Records of requests merged into this one count as its own.
    func setPrayed(_ prayed: Bool, prayerUID: String, on day: String) throws {
        try requireHistoryNow()

        try prayerTransaction {
            let merges = try PrayerMergeProjection(self)
            let canonical = try merges.canonical(prayerUID)
            let before = try resolvedPrayerEvents(on: day).filter { event in
                guard event.personUID == nil, let uid = event.prayerUID else { return false }
                return try uid == prayerUID || merges.canonical(uid) == canonical
            }
            if prayed {
                guard !before.contains(where: \.isLive) else { return }
                let key = Self.prayerEventKey(prayerUID: prayerUID, personUID: nil, on: day)
                let heads = try prayerVersionHeads(PrayerEventChange.self, targetUID: key)
                if try heads.contains(where: { try PrayerSchema.decode(PrayerSchema.EventStatus.self, $0.payloadJSON).cancelled }) {
                    // iCloud can bring the cancellation before the record it cancels.
                    guard let event = before.first(where: { $0.prayerUID == prayerUID }) else {
                        throw Problem.message("This day's prayed record is still arriving from iCloud. Try again in a moment.")
                    }
                    try removePrayerEvent(event, restore: true)
                }
                let live = try resolvedPrayerEvents(on: day).contains { $0.isLive && $0.personUID == nil && $0.prayerUID == prayerUID }
                if !live { _ = try self.prayed(prayerUID: prayerUID, on: day) }
            } else {
                for event in before where event.isLive { try removePrayerEvent(event) }
            }
        }
    }
}


extension StudyActions {
    @discardableResult func configurePrayerAndDeal(timeZoneID: String, quota: Int? = nil, perCategory: Int? = nil, reviewedEntries: [Prayers.HandEntry], at date: Date) throws -> PrayerHand {
        try requireHistoryNow()

        return try prayerTransaction {
            let currentPreview = try previewPrayerSelection(timeZoneID: timeZoneID, quota: quota, perCategory: perCategory, at: date)
            guard currentPreview == reviewedEntries else { throw Problem.message("The prayer selection changed; review it again before saving the first hand") }
            let settings = prayerSettings()
            _ = try setPrayerSettings(timeZoneID: timeZoneID, quota: quota ?? settings.quota, perCategory: perCategory ?? settings.perCategory)
            return try confirmFirstPrayerDeal(at: date)
        }
    }
}

extension Prayers {
    /// Copy every current metadata field before editing one of them. Consumers should reuse
    /// this adapter so an unrelated edit cannot clear requester/topic associations.
    static func request(for item: PrayerItem) -> Request {
        var result = Request(title: String(item.title.prefix(Questions.labelLimit)), body: item.details?.body ?? item.title)
        if let d = item.details {
            result.subjectKind = d.subjectKind; result.personUID = d.personUID; result.personName = d.personName
            result.requestedByUID = d.requestedByUID; result.requestedByName = d.requestedByName; result.topicName = d.topicName
            result.category = d.category; result.priority = d.priority; result.prayOnKind = d.prayOnKind; result.prayOnValue = d.prayOnValue
            result.createdOn = d.createdOn; result.dealKey = d.dealKey; result.isMonument = d.isMonument; result.dailyEnabled = d.dailyEnabled
        }
        return result
    }
}

extension StudyActions {
    func validatePrayerVersionTarget<T: PrayerVersionRecord>(_ type: T.Type, targetUID: String, json: String) throws {
        if type is PrayerWritingDraft.Type { return } // Drafts may outlive an unavailable source.
        let flagUIDs = Set(try prayerRead(QuestionFlag.self).filter { $0.purposeKind == .prayer }.map(\.uid))
        switch type {
        case is PrayerMetadataVersion.Type, is PrayerStateChange.Type, is PrayerSchedule.Type, is PrayerSharingPermission.Type:
            try PrayerSchema.check(flagUIDs.contains(targetUID), "This version's parent prayer is missing")
            if type is PrayerStateChange.Type {
                let p = try PrayerSchema.decode(PrayerSchema.State.self, json)
                if let uid = p.answerEpisodeUID { try PrayerSchema.check(try prayerRead(PrayerAnswerEpisode.self).contains { $0.uid == uid && $0.targetUID == targetUID }, "The answer episode belongs to another prayer") }
            }
        case is PrayerAnswerEpisode.Type:
            let p = try PrayerSchema.decode(PrayerSchema.Answer.self, json)
            try PrayerSchema.check(flagUIDs.contains(targetUID) && p.prayerUID == targetUID, "An answer episode needs its own prayer")
        case is PrayerAnswerRevision.Type:
            let p = try PrayerSchema.decode(PrayerSchema.Answer.self, json)
            guard let episode = try prayerRead(PrayerAnswerEpisode.self).first(where: { $0.uid == targetUID }) else { throw Problem.message("This answer episode is missing") }
            let source = try PrayerSchema.decode(PrayerSchema.Answer.self, episode.payloadJSON)
            try PrayerSchema.check(p.prayerUID == source.prayerUID, "An answer revision belongs to another prayer")
        case is PrayerUpdateAmendment.Type:
            try PrayerSchema.check(try prayerRead(PrayerUpdate.self).contains { $0.uid == targetUID }, "The original update is missing")
        case is PrayerEventChange.Type:
            try PrayerSchema.check(try prayerRead(PrayerEvent.self).contains { Self.prayerEventKey(prayerUID: $0.prayerUID, personUID: $0.personUID, on: $0.on) == targetUID }, "The original prayed event is missing")
        case is PrayerPersonCard.Type:
            let p = try PrayerSchema.decode(PrayerSchema.PersonCard.self, json)
            try PrayerSchema.check(targetUID == p.personUID, "Use the card's canonical person identity")
        case is PrayerSessionAddition.Type:
            let p = try PrayerSchema.decode(PrayerSchema.Addition.self, json)
            try PrayerSchema.check(targetUID == p.on + "/" + (p.prayerUID ?? p.personUID ?? ""), "Use the addition's day and target identity")
            if let uid = p.prayerUID { try PrayerSchema.check(flagUIDs.contains(uid), "The addition's prayer is missing") }
        case is PrayerRequestRedirect.Type:
            let p = try PrayerSchema.decode(PrayerSchema.Redirect.self, json)
            try PrayerSchema.check(flagUIDs.contains(targetUID) && flagUIDs.contains(p.destinationUID) && targetUID != p.destinationUID, "Choose distinct existing prayers for a redirect")
            try PrayerSchema.check(try canonicalPrayerUID(p.destinationUID) != targetUID, "A prayer redirect would create a cycle")
        case is PrayerReminderPolicy.Type: try PrayerSchema.check(targetUID == "prayer-reminders", "Use the shared reminder policy identity")
        default: break // Attachment/alias/shared-reading actions additionally validate their source.
        }
    }
    func mergedPrayerUIDs(into destinationUID: String) throws -> Set<String> {
        let canonical = try canonicalPrayerUID(destinationUID)
        var result: Set<String> = [canonical]
        for uid in Set(try prayerRead(PrayerRequestRedirect.self).map(\.targetUID)) {
            if try canonicalPrayerUID(uid) == canonical { result.insert(uid) }
        }
        return result
    }
}


struct PrayerSetupManifest: Codable, Equatable {
    var requestUIDs: [String]
    var personUIDs: [String]
}

extension StudyActions {
    /// The shared setup's frozen known identities prevent a newly syncing device from
    /// treating the not-yet-arrived requests as an intentionally empty first graph.
    func checkPrayerSetupReadiness(_ settings: Prayers.Settings) throws {
        guard !settings.setupManifestJSON.isEmpty else { throw Problem.message("Review the first prayer selection on this device before dealing") }
        let manifest = try PrayerSchema.decode(PrayerSetupManifest.self, settings.setupManifestJSON)
        let details = Set(try prayerRead(PrayerDetails.self).map(\.uid))
        let flags = Set(try prayerRead(QuestionFlag.self).map(\.uid))
        let people = Set(try prayerRead(PrayerPersonCard.self).map(\.targetUID))
        guard Set(manifest.requestUIDs).isSubset(of: details.intersection(flags)), Set(manifest.personUIDs).isSubset(of: people) else {
            throw Problem.message("Prayer records from the shared setup are still arriving; retry before dealing")
        }
    }
}


extension StudyActions {
    func carriesPrayerHistory(_ uid: String) throws -> Bool {
        let episodes = try prayerRead(PrayerAnswerEpisode.self, #Predicate { $0.targetUID == uid })
        let states = try prayerRead(PrayerStateChange.self, #Predicate { $0.targetUID == uid })
        return !episodes.isEmpty || !states.isEmpty
    }
}
