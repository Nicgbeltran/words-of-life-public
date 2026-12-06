import Foundation

/// The read mirror is independent of the successful local save. No private writing here.
struct PrayerArchiveStatus {
    static let filename = "status.json"
    static func read(beside file: URL) -> [String: Any] {
        let url = file.deletingLastPathComponent().appending(path: filename)
        return (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any]
            ?? ["state": "unknown", "exported_at": NSNull(), "revision": NSNull()]
    }

    static func record(_ state: String, revision: String, beside file: URL) -> [String: Any] {
        var row = read(beside: file)
        row["state"] = state
        row["attempted_revision"] = revision
        row["attempted_at"] = ISO8601DateFormatter().string(from: .now)
        row["retry"] = ["op": "retryPrayerArchive"]
        if state == "ready" {
            row["revision"] = revision
            row["exported_at"] = row["attempted_at"]
            row["archive_size"] = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            row["archive_modified_at"] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { $0.timeIntervalSince1970 } ?? 0
        }
        // Failure to write the status must never turn a failed export into a successful report.
        if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file.deletingLastPathComponent().appending(path: filename), options: .atomic)
        }
        return row
    }
}
