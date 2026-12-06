import Foundation
import Darwin
import CryptoKit

/// Interim crash recovery. These are unfinished drafts, never saved prayer records or evidence.
/// Each editor has its own identity; resuming requires explicitly choosing a saved draft.
struct PrayerUIDraft: Codable, Identifiable, Equatable {
    var id = UUID().uuidString.lowercased()
    var kind: String
    var prayerUID: String?
    var baseUID: String?
    var fields: [String: String] = [:]
    var at = Date.now
    var syncedVersionUID: String? = nil
    /// Both lane envelope formats remain readable; every write normalizes their pointers.
    var syncedHeadUID: String? {
        get { fields["syncedBaseUID"] ?? syncedVersionUID }
        set { syncedVersionUID = newValue; fields["syncedBaseUID"] = newValue }
    }
    mutating func makeIndependentCopy() {
        id = UUID().uuidString.lowercased(); syncedHeadUID = nil
    }
    /// Keep the association seen when writing began, including an absent companion. Recovery
    /// must not silently adopt a newer person's identity or rotation setting as its baseline.
    private struct AssociationBaseline: Codable {
        var hasDetails: Bool
        var subjectKind: String?
        var personUID: String?
        var personName: String?
        var dailyEnabled: Bool?
    }
    mutating func keepAssociationBaseline(_ details: Prayers.Details?) throws {
        let value = AssociationBaseline(hasDetails: details != nil, subjectKind: details?.subjectKind,
                                        personUID: details?.personUID, personName: details?.personName,
                                        dailyEnabled: details?.dailyEnabled)
        fields["associationBaseline"] = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
    func associationBaseline(over current: Prayers.Details?) throws -> Prayers.Details? {
        guard let bytes = fields["associationBaseline"]?.data(using: .utf8) else {
            throw StudyActions.Problem.message("This older draft has no saved association baseline. Review the current association before saving.")
        }
        let value = try JSONDecoder().decode(AssociationBaseline.self, from: bytes)
        guard value.hasDetails else { return nil }
        guard var base = current, let subject = value.subjectKind, let name = value.personName,
              let daily = value.dailyEnabled else {
            throw StudyActions.Problem.message("The original prayer association is unavailable. Keep this draft and retry after sync.")
        }
        base.subjectKind = subject; base.personUID = value.personUID
        base.personName = name; base.dailyEnabled = daily
        return base
    }
    /// An edit keeps its original identity even if that request is temporarily unavailable.
    func requestEditUID(fallback: String? = nil) throws -> String? {
        guard kind == "edit" || fallback != nil else { return nil }
        guard let uid = prayerUID ?? fallback, !uid.isEmpty,
              fallback == nil || fallback == uid else {
            throw StudyActions.Problem.message("The original edit identity is unavailable. Keep this draft and retry recovery; it cannot be saved as a new request.")
        }
        return uid
    }
    var request: Prayers.Request {
        get {
            var r = Prayers.Request(title: fields["title"] ?? "", body: fields["body"] ?? "")
            r.requestedByUID = fields["requestedByUID"]; r.requestedByName = fields["requestedByName"] ?? ""; r.topicName = fields["topicName"] ?? ""
            r.subjectKind = fields["subject"] ?? "topic"; r.personUID = fields["personUID"]; r.personName = fields["personName"] ?? ""
            r.category = fields["category"] ?? "personal"; r.priority = fields["priority"] ?? "normal"
            r.prayOnKind = fields["pinKind"] ?? "none"; r.prayOnValue = fields["pinValue"] ?? ""
            r.createdOn = fields["created"]; r.dealKey = fields["dealKey"] ?? ""
            r.isMonument = fields["monument"] == "true"; r.dailyEnabled = fields["daily"] != "false"
            return r
        }
        set {
            fields["requestedByUID"] = newValue.requestedByUID; fields["requestedByName"] = newValue.requestedByName; fields["topicName"] = newValue.topicName
            fields["title"] = newValue.title; fields["body"] = newValue.body; fields["subject"] = newValue.subjectKind
            fields["personUID"] = newValue.personUID; fields["personName"] = newValue.personName
            fields["category"] = newValue.category; fields["priority"] = newValue.priority
            fields["pinKind"] = newValue.prayOnKind; fields["pinValue"] = newValue.prayOnValue
            fields["created"] = newValue.createdOn; fields["dealKey"] = newValue.dealKey
            fields["monument"] = String(newValue.isMonument); fields["daily"] = String(newValue.dailyEnabled)
        }
    }
}
struct PrayerUIDraftStore {
    let folder: URL
    init(folder: URL) { self.folder = folder.appending(path: "PrayerDrafts", directoryHint: .isDirectory) }
    static func fileID(_ id: String) throws -> String {
        guard !id.isEmpty, !id.hasPrefix("/"), !id.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw CocoaError(.fileWriteInvalidFileName) }
        if id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) { return id }
        // Opaque synced IDs are data, never paths. This prefix cannot clash with safe IDs.
        return "_opaque_" + SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func url(_ id: String) throws -> URL {
        folder.appendingPathComponent(try Self.fileID(id) + ".json")
    }
    func save(_ draft: PrayerUIDraft) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: url(draft.id), options: .atomic)
    }
    func remove(_ id: String, lease: PrayerUIDraftLease? = nil) throws {
        let held = try lease ?? PrayerUIDraftLease(store: self, id: id)
        guard held.matches(store: self, id: id) else { throw CocoaError(.fileWriteNoPermission) }
        let file = try url(id)
        try withExtendedLifetime(held) {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
    struct Read {
        var drafts: [PrayerUIDraft] = []
        var unreadable: [URL] = []
    }
    func read() throws -> Read {
        guard FileManager.default.fileExists(atPath: folder.path) else { return Read() }
        var result = Read()
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            do {
                guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
                let draft = try JSONDecoder().decode(PrayerUIDraft.self, from: Data(contentsOf: file))
                guard try url(draft.id).lastPathComponent == file.lastPathComponent else { throw CocoaError(.fileReadCorruptFile) }
                result.drafts.append(draft)
            } catch { result.unreadable.append(file) }
        }
        result.drafts.sort { $0.at > $1.at }
        return result
    }
}

/// Advisory lease held only while a human editor is open. The OS releases it after a crash.
/// A second window cannot overwrite or remove the first window's recovery file.
final class PrayerUIDraftLease {
    private let descriptor: Int32
    private let folder: URL
    private let id: String
    init(store: PrayerUIDraftStore, id: String) throws {
        let fileID = try PrayerUIDraftStore.fileID(id)
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        let path = store.folder.appendingPathComponent(fileID + ".lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw StudyActions.Problem.message("This draft is already open in another window. Close that editor before resuming it here, or start an independent new draft.")
        }
        descriptor = fd
        folder = store.folder.resolvingSymlinksInPath(); self.id = id
    }
    func matches(store: PrayerUIDraftStore, id: String) -> Bool { self.id == id && folder == store.folder.resolvingSymlinksInPath() }
    deinit { flock(descriptor, LOCK_UN); close(descriptor) }
}
