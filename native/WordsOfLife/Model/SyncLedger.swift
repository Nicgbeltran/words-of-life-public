import Foundation

// What iCloud sync has done, in words that never claim more than its events show (the newcomer
// walkthrough's idea 49). The sidebar said "Synced 10:45" after any successful event, which reads as
// "your iPad has it". NSPersistentCloudKitContainer posts an event as each setup, import (changes
// coming in) and export (this device's changes going up) starts and ends; this ledger keeps them:
//
// - **Sent** only when an export that *started after* this device's last change finished well
//   (an export that began earlier may not hold it). Until then: "Changes from 10:44 not sent yet".
// - **Received** is the end of the last import that worked: what iCloud had then is here.
// - **Never "your other device has it"**: nothing here hears from the other device. The words say
//   iCloud has it; the other device takes it in when it next syncs.
// - A failure is said until the same kind of event works again, in plain words for the usual
//   causes (no iCloud account, offline, iCloud full).
// - The last times that worked are kept beside the store (its folder, not the preferences, which a
//   test copy shares), so the next launch can say "Last received yesterday 21:40" before any event.

struct SyncLedger: Codable, Equatable {
    enum Kind: String, Codable { case setup, `import`, export }

    /// One event, as NSPersistentCloudKitContainer.Event gives it (made from one in AppModel; tests
    /// make them by hand).
    struct Event: Equatable {
        var id: UUID
        var kind: Kind
        var start: Date
        var end: Date?
        var succeeded: Bool
        var errorDomain: String?
        var errorCode: Int?
        var errorWords: String?
    }

    struct Failure: Codable, Equatable {
        var kind: Kind
        var at: Date
        var words: String
    }

    enum Account: String, Codable { case available, noAccount, restricted, temporarilyUnavailable, unknown }

    /// The events under way (by kind), and when this device last changed the study.
    var running: [UUID: Kind] = [:]
    var lastChange: Date?
    /// The start and end of the newest export and import that worked.
    var sentStart: Date?
    var sentAt: Date?
    var receivedAt: Date?
    var setUpAt: Date?
    var failure: Failure?
    var account: Account?
    /// Local persistence is distinct from a CloudKit export/import.
    var localSaveFailure: String?
    /// Lane N2: older writing isn't moved yet, because the copy of the study before it couldn't be
    /// made (Store.n2Backup). A quiet line in the details; not kept between launches.
    var olderWritingWaits = false
    /// This launch's update had no copy of the study made before it (`Store.schemaCopyFailed`). Said for that launch.
    var updateCopyFailed = false
    var leavesWait = false
    var sermonLeavesWait = false
    var heldLeaves = 0
    var olderDeviceLeaves = 0

    /// Kept between launches: the times that worked, and the last change (a change the app quit
    /// before sending still reads as not sent, until an export after it works).
    enum CodingKeys: String, CodingKey { case lastChange, sentStart, sentAt, receivedAt, setUpAt, failure, localSaveFailure }

    mutating func apply(_ event: Event) {
        guard let end = event.end else {
            running[event.id] = event.kind
            return
        }
        running[event.id] = nil
        if event.succeeded {
            switch event.kind {
            case .export:
                if sentStart.map({ event.start >= $0 }) ?? true { sentStart = event.start; sentAt = end }
            case .import: receivedAt = max(receivedAt ?? end, end)
            case .setup: setUpAt = end
            }
            if failure?.kind == event.kind, end >= (failure?.at ?? end) { failure = nil }
        } else if failure.map({ end >= $0.at }) ?? true {
            failure = Failure(kind: event.kind, at: end, words: Self.words(domain: event.errorDomain, code: event.errorCode, otherwise: event.errorWords))
        }
    }

    mutating func changed(at date: Date) {
        if lastChange.map({ date > $0 }) ?? true { lastChange = date }
    }

    var sending: Bool { running.values.contains(.export) }
    var receiving: Bool { running.values.contains(.import) }
    /// This device changed the study after the start of the last export that worked (or none has).
    var waitingToSend: Bool {
        guard let lastChange else { return false }
        return sentStart.map { lastChange > $0 } ?? true
    }

    enum Tone: Equatable { case quiet, good, waiting, bad }

    struct Line: Equatable {
        var symbol: String
        var words: String
        var tone: Tone
    }

    /// The sidebar's line. `enabled`: this copy syncs at all; `problem`: it couldn't start.
    func headline(enabled: Bool, problem: String?, device: String, now: Date = .now) -> Line {
        if let localSaveFailure { return Line(symbol: "exclamationmark.triangle", words: "Not saved here: " + localSaveFailure, tone: .bad) }
        if !enabled { return Line(symbol: "icloud.slash", words: "On this \(device) only", tone: .quiet) }
        if let problem { return Line(symbol: "exclamationmark.icloud", words: problem, tone: .bad) }
        if account == .noAccount { return Line(symbol: "exclamationmark.icloud", words: "Not signed in to iCloud", tone: .bad) }
        if let failure { return Line(symbol: "exclamationmark.icloud", words: "iCloud: \(failure.words)", tone: .bad) }
        if sending { return Line(symbol: "icloud.and.arrow.up", words: "Sending changes to iCloud…", tone: .waiting) }
        if receiving { return Line(symbol: "icloud.and.arrow.down", words: "Receiving from iCloud…", tone: .waiting) }
        if waitingToSend, let lastChange {
            return Line(symbol: "icloud.and.arrow.up", words: "Changes from \(Self.time(lastChange, now: now)) not sent yet", tone: .waiting)
        }
        if let sentAt, lastChange != nil {
            return Line(symbol: "checkmark.icloud", words: "Your changes are in iCloud (\(Self.time(sentAt, now: now)))", tone: .good)
        }
        if let receivedAt { return Line(symbol: "icloud", words: "Received from iCloud \(Self.time(receivedAt, now: now))", tone: .quiet) }
        if setUpAt != nil { return Line(symbol: "icloud", words: "iCloud sync on", tone: .quiet) }
        return Line(symbol: "icloud", words: "Connecting to iCloud…", tone: .quiet)
    }

    /// Each thing known, for the popover and the readiness page.
    func details(enabled: Bool, device: String, now: Date = .now) -> [String] {
        var local = (localSaveFailure.map { ["The last local save failed: \($0). Keep your writing open and retry."] }
            ?? lastChange.map { ["Last saved on this \(device): \(Self.time($0, now: now))."] } ?? [])

        local += updateCopyFailed ? ["The study couldn’t be copied before this update (is this \(device) nearly full?). The older copies and the daily backups are kept."] : []
        local += sermonLeavesWait ? ["Sermon handwriting not moved yet: no checked backup."] : []
        local += (leavesWait ? ["Handwriting not moved yet: no checked backup."] : [])
            + (heldLeaves > 0 ? ["\(heldLeaves) notes kept in the drawing box: their old page history could not yet be moved."] : [])
            + (olderWritingWaits ? ["Older writing not updated yet: the study couldn’t be backed up first. It’s tried again at the next launch."] : [])
        if olderDeviceLeaves > 0 { local.append("\(olderDeviceLeaves) notes: Edited on an older device. Their drawings open separately beside the leaf.") }
        guard enabled else {
            return local + ["This copy of Words of Life doesn’t sync (a test copy, or iCloud is turned off for it): what you write stays on this \(device)."]
        }
        var lines: [String] = local
        if let lastChange {
            lines.append(waitingToSend
                ? "You changed the study at \(Self.time(lastChange, now: now)); that hasn’t gone to iCloud yet" + (sending ? " (sending now)." : ".")
                : "Your last change (\(Self.time(lastChange, now: now))) went to iCloud at \(Self.time(sentAt ?? lastChange, now: now)).")
        } else if let sentAt {
            lines.append("Last sent to iCloud \(Self.time(sentAt, now: now)).")
        }
        if let receivedAt { lines.append("Last received from iCloud \(Self.time(receivedAt, now: now)): what iCloud had then is here.") }
        if let failure { lines.append("The last \(failure.kind == .import ? "receiving" : failure.kind == .export ? "sending" : "setting up") failed at \(Self.time(failure.at, now: now)): \(failure.words). It’s tried again by itself.") }
        switch account {
        case .noAccount?: lines.append("This \(device) isn’t signed in to iCloud, so nothing syncs.")
        case .restricted?: lines.append("iCloud is restricted on this \(device) (Screen Time or a profile).")
        case .temporarilyUnavailable?: lines.append("iCloud is signing in again on this \(device); sync waits for it.")
        default: break
        }
        lines.append("This says what iCloud has, not what your other devices have: each takes the changes in when it next syncs (open, and online).")
        return lines
    }

    /// Plain words for the usual causes; otherwise the system's own.
    static func words(domain: String?, code: Int?, otherwise: String?) -> String {
        if code == 134400 { return "not signed in to iCloud" }
        if domain == NSURLErrorDomain { return "offline; changes wait until this device is online" }
        if domain == "CKErrorDomain", let code {
            switch code {
            case 3, 4: return "offline; changes wait until this device is online"
            case 25: return "your iCloud storage is full, so changes can’t go up"
            case 9: return "not signed in to iCloud"
            case 6, 7: return "iCloud is busy; it’s tried again shortly"
            default: break
            }
        }
        return otherwise ?? "an unknown error"
    }

    static func time(_ date: Date, now: Date = .now) -> String { ReadingAcross.when(date, now: now) }

    // MARK: Kept beside the store

    static func file(in folder: URL) -> URL { folder.appending(path: "SyncLedger.json") }

    static func read(in folder: URL) -> SyncLedger {
        (try? Data(contentsOf: file(in: folder))).flatMap { try? JSONDecoder().decode(SyncLedger.self, from: $0) } ?? SyncLedger()
    }

    private static let writeQueue = DispatchQueue(label: "wordsoflife.sync-ledger-write", qos: .utility)

    private func writeLocked(in folder: URL) {
        try? JSONEncoder().encode(self).write(to: Self.file(in: folder), options: .atomic)
    }

    func write(in folder: URL) {
        let copy = self
        Self.writeQueue.sync { copy.writeLocked(in: folder) }
    }

    /// Writes the ledger off the main thread on the same serial queue as `write(in:)` so local saves
    /// never block clicks and an earlier async snapshot can never overwrite a later sync write.
    func writeAsync(in folder: URL) {
        let copy = self
        Self.writeQueue.async {
            copy.writeLocked(in: folder)
        }
    }
}

extension Store {
    /// For the words only: whether this copy syncs. A debug run on a scratch store (which never
    /// syncs) can show what a syncing device says, for screenshots (`WOL_PRETEND_SYNC=1`); nothing
    /// syncs either way.
    static var syncShown: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["WOL_PRETEND_SYNC"] == "1" { return true }
        #endif
        return syncEnabled
    }
}

/// A drawing a note names that isn't in this study (yet): still arriving from iCloud when sync is
/// on (its record comes separately from the note's), or not here at all when it's off.
enum DrawingArrival: Equatable {
    case arriving(from: String?)
    case missing

    static func of(syncEnabled: Bool, writtenOn device: String?) -> DrawingArrival {
        syncEnabled ? .arriving(from: device) : .missing
    }

    var title: String {
        switch self {
        case .arriving: "Handwriting still arriving from iCloud"
        case .missing: "Handwriting not in this study"
        }
    }

    var detail: String {
        switch self {
        case .arriving(let device):
            "The note is here and its drawing is on its way: drawings come separately and can follow a little later"
                + (device.map { ". It was written on \(Device.phrase($0)), which sends it the next time it syncs (open and online)." } ?? ".")
        case .missing:
            "This copy doesn’t sync, and the drawing was never brought into it. Nothing is wrong with the note."
        }
    }
}

extension StudyActions {
    /// The device that saved the revision first naming a drawing, for "written on the iPad".
    func deviceWriting(drawing uid: String) -> String? {
        let link = "(drawing:\(uid))"
        return fetch(NoteRevision.self).filter { $0.body.contains(link) }.min { $0.createdAt < $1.createdAt }.map(\.device).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Drawings the live notes' current words name that aren't in this study (yet).
    func missingDrawings() -> [String] {
        let have = Set(fetch(Drawing.self).map(\.uid))
        let live = Set(fetch(Note.self, #Predicate { $0.deletedAt == nil }).map(\.uid))
        var wanted: [String] = []
        for (uid, words) in currentWords() where live.contains(uid) {
            wanted += DrawingFormat.references(in: words.body).filter { !have.contains($0) }
        }
        return Array(Set(wanted)).sorted()
    }
}
