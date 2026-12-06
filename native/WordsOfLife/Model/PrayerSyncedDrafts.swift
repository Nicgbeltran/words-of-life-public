import Foundation

/// A local recovery envelope points at the version actually observed on this device.
/// Synced payloads exclude that pointer; it is assigned when a version is explicitly resumed.
enum PrayerSyncedDrafts {
    struct Version: Identifiable, Equatable {
        var id: String
        var draftID: String
        var payload: PrayerSchema.WritingDraft
        var draft: PrayerUIDraft
        var at: Date
    }
    @MainActor static func versions(_ actions: StudyActions, id: String? = nil) throws -> [Version] {
        let rows = try actions.prayerVersions(PrayerWritingDraft.self, targetUID: id)
        var result: [Version] = []
        for group in Dictionary(grouping: rows, by: \.targetUID).values {
            for row in try StudyActions.prayerVersionHeads(group) {
                try PrayerSchema.validate(PrayerWritingDraft.self, row.payloadJSON)
                let p = try PrayerSchema.decode(PrayerSchema.WritingDraft.self, row.payloadJSON)
                let draft = try recovered(p, target: row.targetUID, version: row.uid, at: row.createdAt)
                result.append(.init(id: row.uid, draftID: row.targetUID, payload: p, draft: draft, at: row.createdAt))
            }
        }
        return result.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }
    static func recovered(_ p: PrayerSchema.WritingDraft, target: String, version: String, at: Date = .now) throws -> PrayerUIDraft {
        var draft: PrayerUIDraft
        if let envelope = try? PrayerSchema.decode(PrayerUIDraft.self, p.writing) {
            guard envelope.id == target, envelope.prayerUID == p.sourceUID, envelope.baseUID == p.observedBaseUID else {
                throw StudyActions.Problem.message("The synced draft's identity does not match its writing. Its original version is retained.")
            }
            draft = envelope
        } else {
            draft = PrayerUIDraft(id: target, kind: p.kind, prayerUID: p.sourceUID, baseUID: p.observedBaseUID,
                                  fields: ["words": p.writing, "plainWriting": "true"], at: at)
        }
        draft.syncedHeadUID = version
        return draft
    }
    static func payload(_ draft: PrayerUIDraft, disposition: String = "pending") throws -> PrayerSchema.WritingDraft {
        var envelope = draft; envelope.syncedHeadUID = nil
        let kind: String
        switch draft.kind {
        case "capture": kind = draft.fields["updating"] == "true" ? "update" : "request"
        case "answer", "episode-answer": kind = "answer"
        case "update", "amendment": kind = "update"
        case "sunday": kind = "sunday"
        case "review", "paste", "permission", "alias", "ending", "link", "roles", "study-response", "shared-reading": kind = "review"
        default: kind = "request"
        }
        let writing = draft.fields["plainWriting"] == "true" ? draft.fields["words"] ?? "" : try PrayerSchema.json(envelope)
        return .init(kind: kind, writing: writing, observedBaseUID: draft.baseUID, sourceUID: draft.prayerUID, disposition: disposition)
    }
    /// Local first, then the synced append-only graph. A failed sync leaves fast recovery intact.
    @discardableResult @MainActor static func keep(_ draft: inout PrayerUIDraft, actions: StudyActions, folder: URL) throws -> Bool {
        let store = PrayerUIDraftStore(folder: folder)
        try store.save(draft)
        let changed = try publish(&draft, actions: actions)
        try store.save(draft)
        return changed
    }
    @discardableResult @MainActor static func publish(_ draft: inout PrayerUIDraft, actions: StudyActions) throws -> Bool {
        let p = try payload(draft)
        let all = try versions(actions, id: draft.id)
        guard all.allSatisfy({ $0.payload.disposition == "pending" }) else { throw StudyActions.Problem.message("This draft was applied or dismissed elsewhere. Local recovery is retained; compare before continuing.") }
        if let base = draft.syncedHeadUID, let row = all.first(where: { $0.id == base }), sameWriting(row.payload, p) { draft.syncedHeadUID = base; return false }
        let row = try actions.savePrayerDraft(uid: draft.id, p, from: draft.syncedHeadUID)
        draft.syncedHeadUID = row.uid
        return true
    }
    private static func sameWriting(_ a: PrayerSchema.WritingDraft, _ b: PrayerSchema.WritingDraft) -> Bool {
        guard a.kind == b.kind, a.observedBaseUID == b.observedBaseUID, a.sourceUID == b.sourceUID,
              a.disposition == b.disposition else { return false }
        if a.writing == b.writing { return true }
        guard var left = try? PrayerSchema.decode(PrayerUIDraft.self, a.writing),
              var right = try? PrayerSchema.decode(PrayerUIDraft.self, b.writing) else { return false }
        left.at = .distantPast; right.at = .distantPast
        left.syncedHeadUID = nil; right.syncedHeadUID = nil
        return left == right
    }
    static func hasLocalRecovery(_ draft: PrayerUIDraft, folder: URL) -> Bool {
        guard let saved = try? PrayerUIDraftStore(folder: folder).read().drafts.first(where: { $0.id == draft.id }) else { return false }
        return saved.kind == draft.kind && saved.prayerUID == draft.prayerUID && saved.baseUID == draft.baseUID && saved.fields == draft.fields
    }
    static func sameRecoveryWriting(_ a: PrayerUIDraft, _ b: PrayerUIDraft) -> Bool {
        var left = a, right = b
        left.at = .distantPast; right.at = .distantPast
        left.syncedHeadUID = nil; right.syncedHeadUID = nil
        return left == right
    }
    /// Applying/dismissing uses the exact sole pending head, and shares the action transaction.
    /// A concurrent or already-decided version never silently applies or reopens a draft.
    @MainActor static func finish(_ draft: PrayerUIDraft, actions: StudyActions, disposition: String,
                                  apply: () throws -> Void = {}) throws {
        try actions.prayerTransaction {
            try checkPending(draft, actions: actions)
            try apply()
            _ = try actions.savePrayerDraft(uid: draft.id, payload(draft, disposition: disposition), from: draft.syncedHeadUID)
        }
    }
    @MainActor static func checkPending(_ draft: PrayerUIDraft, actions: StudyActions) throws {
        let heads = try versions(actions, id: draft.id)
        guard (heads.isEmpty && draft.syncedHeadUID == nil) ||
                (heads.count == 1 && heads.first?.id == draft.syncedHeadUID && heads.first?.payload.disposition == "pending") else {
            throw StudyActions.Problem.message("This draft changed on another device or needs a version comparison. Keep your words and review unfinished writing before applying or dismissing it.")
        }
    }
    /// Resolves only the exact compared heads. Later arrivals force another review.
    @MainActor static func resolve(_ draft: PrayerUIDraft, compared: [Version], actions: StudyActions) throws -> PrayerUIDraft {
        try actions.prayerTransaction {
            let current = try versions(actions, id: draft.id)
            guard !compared.isEmpty, Set(current.map(\.id)) == Set(compared.map(\.id)), compared.allSatisfy({ $0.draftID == draft.id }) else {
                throw StudyActions.Problem.message("Draft versions changed during comparison. Refresh and compare again.")
            }
            var result = draft
            let row = try actions.savePrayerDraft(uid: draft.id, payload(draft), from: compared[0].id, resolving: compared.dropFirst().map(\.id))
            result.syncedHeadUID = row.uid
            return result
        }
    }
}
