import Foundation

/// Local recovery is immediate. Only quiet writing or an explicit lifecycle flush appends a
/// synced version. The editor keeps its observed branch, even if another device adds a head.
@MainActor final class PrayerDraftAutosave {
    private var task: Task<Void, Never>?
    private var pending: (() throws -> Void)?
    private var synced: PrayerUIDraft?
    private var stopped = false
    private var wroteLocal = false
    var hasWriting: Bool { wroteLocal }
    let delay: UInt64
    init(delay: UInt64 = 600_000_000) { self.delay = delay }

    func keep(_ draft: inout PrayerUIDraft, actions: StudyActions, folder: URL, flush: Bool,
              changed: @escaping () -> Void, failed: @escaping (Error) -> Void) throws {
        try actions.requireHistoryNow()
        guard !stopped else { return }
        adoptVersion(&draft)
        try PrayerUIDraftStore(folder: folder).save(draft)
        wroteLocal = true
        task?.cancel(); task = nil; pending = nil
        if flush {
            if try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder) { changed() }
            synced = draft
        } else {
            let snapshot = draft
            let actions = actions.maintenance // this accepted writing may flush after the window changes mode
            pending = { [weak self] in
                guard let self else { return }
                var writing = snapshot
                if try PrayerSyncedDrafts.keep(&writing, actions: actions, folder: folder) { changed() }
                self.synced = writing
            }
            task = Task { [weak self, delay] in
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
                guard let self, !Task.isCancelled else { return }
                let save = self.pending; self.pending = nil; self.task = nil
                do { try save?() } catch { failed(error) }
            }
        }
    }
    private func adoptVersion(_ draft: inout PrayerUIDraft) {
        if let synced, synced.id == draft.id { draft.syncedHeadUID = synced.syncedHeadUID }
    }
    /// Cancel queued writing before deciding the draft, then use the version this editor saved.
    /// The terminal guard prevents onDisappear/onChange from reviving a decided draft.
    func finish(_ input: PrayerUIDraft, actions: StudyActions, disposition: String,
                apply: () throws -> Void = {}) throws {
        try actions.requireHistoryNow()
        task?.cancel(); task = nil; pending = nil
        var draft = input
        adoptVersion(&draft)
        try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: disposition, apply: apply)
        stopped = true
    }
}

/// Review editor snapshots retain observed heads and original hand provenance without schema
/// changes. Review checkboxes are deliberately reset on resume, never treated as fresh consent.
enum PrayerReviewDraftFields {
    struct Roles: Codable, Equatable {
        var base: Prayers.Roles?
        var alternatives: Set<Prayers.Roles>
    }
    struct Permission: Codable, Equatable {
        var value: PrayerSchema.Permission
        var expiry: Bool
        var expiryDay: String
        var heads: [String]
        var resolving: Bool
    }
    struct Alias: Codable, Equatable {
        var hand: PrayerUI.HandSnapshot
        var index: Int
        var selected: String
        var promoting: Bool
        var newUID: String
        var heads: [String]
        var resolving: Bool
        var unlink: Bool
    }
    static func read<T: Decodable>(_ type: T.Type, from draft: PrayerUIDraft) throws -> T {
        guard let json = draft.fields["review"] else { throw StudyActions.Problem.message("This review draft is incomplete. Its original recovery is retained.") }
        return try PrayerSchema.decode(type, json)
    }
    /// A missing handler cannot claim that keeping unfinished writing succeeded.
    static func keepForClose(_ keep: (() -> Bool)?) -> Bool { keep?() == true }
}
