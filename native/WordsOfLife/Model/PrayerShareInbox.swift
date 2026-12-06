import Foundation

/// A share extension hands over only the content explicitly selected by the user. This local
/// intake is not a study write; confirmation uses StudyActions in the foreground app.
enum PrayerShareInbox {
    static let group = AppIdentity.appGroup
    static var folder: URL? {
        PublicEdition.groupContainer(group)?.appending(path: "PrayerCapture", directoryHint: .isDirectory)
    }
    static func receive(_ draft: PrayerCaptureDraft, in folder: URL) throws {
        _ = try PrayerCaptureDraft.reviewedInput(text: draft.text, source: draft.sourceURL)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: folder.appending(path: draft.id.uuidString + ".json"), options: .atomic)
    }
    static func pending(in folder: URL) throws -> [PrayerCaptureDraft] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.map { file in
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw StudyActions.Problem.message("A shared draft isn't a regular file")
            }
            guard (values.fileSize ?? 0) <= 800_000 else { throw StudyActions.Problem.message("A shared draft is too large to read") }
            let data = try Data(contentsOf: file)
            guard data.count <= 800_000 else { throw StudyActions.Problem.message("A shared draft is too large to read") }
            let value = try JSONDecoder().decode(PrayerCaptureDraft.self, from: data)
            _ = try PrayerCaptureDraft.reviewedInput(text: value.text, source: value.sourceURL)
            guard file.lastPathComponent == value.id.uuidString + ".json" else { throw StudyActions.Problem.message("A shared draft has a mismatched identity") }
            return value
        }
    }
    static func remove(_ id: UUID, in folder: URL) throws {
        let file = folder.appending(path: id.uuidString + ".json")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}

extension AppModel {
    func takeSharedPrayerCaptures() {
        guard keepsArchive && Self.keepsViewSettings, let folder = PrayerShareInbox.folder else { return }
        do {
            for draft in try PrayerShareInbox.pending(in: folder) { beginPrayerCapture(draft, fromInbox: true) }
        } catch { report(error) } // unreadable drafts stay on disk, never silently discarded
    }
    func finishPrayerCapture(_ id: UUID) {
        guard prayerCapture?.id == id else { return }
        if keepsArchive && Self.keepsViewSettings, let folder = PrayerShareInbox.folder {
            do { try PrayerShareInbox.remove(id, in: folder) } catch { report(error) }
        }
        prayerCapture = nil
    }
    /// A failed recovery must be closable without deleting or rewriting either file.
    /// Ignore automatic redelivery in this window; an explicit Resume can still retry it.
    func closePrayerCaptureWithoutChangingRecovery(_ id: UUID) {
        deferredPrayerCaptureIDs.insert(id)
        pendingPrayerCaptures.removeAll { $0.id == id }
        if prayerCapture?.id == id { prayerCapture = nil }
    }
    /// Called after the old sheet has dismissed, so it cannot dismiss the next draft.
    func resumePrayerCaptureQueue() {
        guard prayerCapture == nil else { return }
        pendingPrayerCaptures.removeAll { deferredPrayerCaptureIDs.contains($0.id) }
        if !pendingPrayerCaptures.isEmpty { beginPrayerCapture(pendingPrayerCaptures.removeFirst()) }
        else { takeSharedPrayerCaptures() }
    }
}
