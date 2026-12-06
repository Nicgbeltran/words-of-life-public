import Foundation

/// Acquire before reading so a retry resumes the recovery held by the previous editor.
/// Failure releases the lease and leaves both local recovery and the share inbox untouched.
struct PrayerCaptureRecovery {
    let draft: PrayerUIDraft
    let lease: PrayerUIDraftLease

    init(store: PrayerUIDraftStore, draft: PrayerUIDraft, recovered: PrayerUIDraft? = nil) throws {
        let lease = try PrayerUIDraftLease(store: store, id: draft.id)
        self.draft = try withExtendedLifetime(lease) {
            let read = try store.read()
            let filename = try PrayerUIDraftStore.fileID(draft.id) + ".json"
            guard !read.unreadable.contains(where: { $0.lastPathComponent == filename }) else {
                throw StudyActions.Problem.message("The recovery file is unreadable and kept unchanged. Recover it from unfinished writing before continuing.")
            }
            return recovered ?? read.drafts.first(where: { $0.id == draft.id }) ?? draft
        }
        self.lease = lease
    }
}
