import CryptoKit
import Foundation
import SwiftData

/// A recording is an address and alignment, never audio kept in the study.
@Model
final class SermonRecording {
    var uid: String = ""
    var sessionUID: String = ""
    @Attribute(.allowsCloudEncryption) var choiceJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date? = nil

    init(sessionUID: String, choiceJSON: String = "{}") {
        self.uid = "recording/" + sessionUID
        self.sessionUID = sessionUID
        self.choiceJSON = choiceJSON
    }
    var choice: SermonRecordings.Choice? { try? SermonRecordings.decode(choiceJSON) }
}

/// Immutable edges. recordingUID identifies the chosen source, not the mutable setting:
/// recording/<sermon>#<source hash>. Nudges keep it; replacing the source never reuses its spans.
@Model
final class ListeningSpan {
    var uid: String = ""
    var sessionUID: String = ""
    var recordingUID: String = ""
    var edge: String = "start"
    var spanUID: String = ""
    var at: Date = Date.now
    var seconds: Double = 0
    var rate: Double = 1
    var device: String = ""

    init(uid: String = UUID().uuidString.lowercased(), sessionUID: String, recordingUID: String,
         edge: String, spanUID: String = "", at: Date = .now, seconds: Double, rate: Double = 1, device: String = "") {
        self.uid = uid; self.sessionUID = sessionUID; self.recordingUID = recordingUID
        self.edge = edge; self.spanUID = edge == "start" ? uid : spanUID
        self.at = at; self.seconds = seconds; self.rate = rate; self.device = device
    }
}

enum SermonRecordings {
    struct Choice: Codable, Equatable, Sendable {
        var kind: String
        var link: String
        var vaultDocument: String = ""
        var startsAt: Double = 0
    }
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "aiff", "aif", "caf", "flac", "ogg", "opus"]

    static func checked(_ choice: Choice) throws -> Choice {
        guard ["audio", "youtube", "vault"].contains(choice.kind), choice.startsAt.isFinite, choice.startsAt >= 0,
              let url = URL(string: choice.link), let scheme = url.scheme?.lowercased(),
              ["https", "http", "file"].contains(scheme),
              url.isFileURL || !(url.host ?? "").isEmpty,
              !url.isFileURL || (choice.kind == "audio" && audioExtensions.contains(url.pathExtension.lowercased())),
              choice.kind != "youtube" || youtube(url) else {
            throw StudyActions.Problem.message("Give a recording link and a finite Starts at of zero or more seconds")
        }
        return choice
    }
    static func youtube(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
    }
    static func pasted(_ text: String) throws -> Choice {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: link)
        return try checked(Choice(kind: url.map(youtube) == true ? "youtube" : "audio", link: link))
    }
    static func encode(_ choice: Choice) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(checked(choice)), as: UTF8.self)
    }
    static func decode(_ text: String) throws -> Choice { try checked(JSONDecoder().decode(Choice.self, from: Data(text.utf8))) }
    static func sourceUIDIfPresent(_ row: SermonRecording?) -> String? { row.flatMap(sourceUID) }
    static func sourceUID(_ row: SermonRecording) -> String? {
        guard let c = row.choice else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: [c.kind, c.link, c.vaultDocument], options: [.sortedKeys, .withoutEscapingSlashes])
        return row.uid + "#" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    /// Newest update, then lowest logical record uid. Exact duplicates of that uid/date need a
    /// portable final key too: removal wins, then the complete atomic choice and creation date.
    /// Never use a device-local persistentModelID or fetch order as a tie-break.
    static func precedes(_ a: SermonRecording, _ b: SermonRecording) -> Bool {
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        if a.uid != b.uid { return a.uid < b.uid }
        return tieKey(a) < tieKey(b)
    }
    static func tieKey(_ row: SermonRecording) -> String {
        [row.removedAt == nil ? "1" : "0", row.choiceJSON, String(row.createdAt.timeIntervalSinceReferenceDate),
         row.removedAt.map { String($0.timeIntervalSinceReferenceDate) } ?? "", row.sessionUID].joined(separator: "\u{001f}")
    }
    static func current(_ rows: [SermonRecording]) -> SermonRecording? { rows.sorted(by: precedes).first }
    static func momentRecording(_ row: SermonRecording?, length: Double? = nil) -> ListeningMoments.Recording? {
        guard let row, row.removedAt == nil, let c = row.choice, let source = sourceUID(row) else { return nil }
        return .init(sessionUID: row.sessionUID, recordingUID: source, startsAt: c.startsAt, length: length)
    }
    static func openURL(_ choice: Choice, seconds: Double) -> URL? {
        guard seconds.isFinite, seconds >= 0, var parts = URLComponents(string: choice.link),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        let second = String(Int(min(seconds.rounded(.down), Double(Int.max / 2))))
        if parts.url.map(youtube) == true {
            parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "t" && $0.name != "start" } + [.init(name: "t", value: second)]
            parts.fragment = nil
        } else { parts.fragment = "t=" + second }
        return parts.url
    }
}

/// Only writing dates enter this rule. A reference typed in the note cannot invent a moment.
enum ListeningMoments {
    struct Recording: Equatable, Sendable {
        var sessionUID: String
        var recordingUID: String
        var startsAt: Double
        var length: Double? = nil
    }
    struct Edge: Equatable, Sendable {
        var uid: String
        var sessionUID: String
        var recordingUID: String
        var edge: String
        var spanUID: String
        var at: Date
        var seconds: Double
        var rate: Double
        var device: String
    }
    static func edge(_ span: ListeningSpan) -> Edge {
        .init(uid: span.uid, sessionUID: span.sessionUID, recordingUID: span.recordingUID, edge: span.edge,
              spanUID: span.spanUID, at: span.at, seconds: span.seconds, rate: span.rate, device: span.device)
    }
    static func moment(at writing: Date, recording: Recording?, spans: [Edge], sermonStart: Date?, lastWritten: Date?) -> Double? {
        guard let recording, recording.startsAt.isFinite, recording.startsAt >= 0 else { return nil }
        // Supply the whole study's edges: another recording or sermon on this device also
        // ends the trajectory of a crashed player. Filter candidates only after that boundary.
        let allStarts = spans.filter { $0.edge == "start" && $0.uid == $0.spanUID && $0.rate.isFinite && $0.rate > 0 && $0.seconds.isFinite }
        let edges = spans.filter { $0.sessionUID == recording.sessionUID && $0.recordingUID == recording.recordingUID }
        let starts = allStarts.filter { $0.sessionUID == recording.sessionUID && $0.recordingUID == recording.recordingUID }
            .sorted { $0.at == $1.at ? $0.uid < $1.uid : $0.at > $1.at }
        var seconds: Double?
        for start in starts where writing >= start.at {
            let end = edges.filter { $0.edge == "end" && $0.spanUID == start.uid && $0.at >= start.at }
                .map(\.at).min()
            // A crashed open span stops before the next play on that device, even if later writing exists.
            let next = allStarts.filter { $0.device == start.device && $0.at > start.at }.map(\.at).min()
            let limit = end ?? lastWritten
            guard let limit, writing <= limit, next.map({ writing < $0 }) ?? true else { continue }
            seconds = start.seconds + writing.timeIntervalSince(start.at) * start.rate
            break
        }
        if seconds == nil, let sermonStart { seconds = writing.timeIntervalSince(sermonStart) + recording.startsAt }
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        if let length = recording.length, length.isFinite, seconds > length { return nil }
        return seconds
    }
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max / 2) else { return "0:00" }
        let s = Int(seconds.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension StudyActions {
    func recording(of sermon: SermonSession, includingRemoved: Bool = false) -> SermonRecording? {
        let uid = sermon.uid
        let row = SermonRecordings.current(fetch(SermonRecording.self, #Predicate { $0.sessionUID == uid }))
        return includingRemoved || row?.removedAt == nil ? row : nil
    }
    @discardableResult
    func setRecording(_ sermon: SermonSession, choice: SermonRecordings.Choice) throws -> SermonRecording {
        let json = try SermonRecordings.encode(choice)
        guard sermon.deletedAt == nil else { throw Problem.message("Restore that sermon from Trash first") }
        try saveWaiting()
        do {
            let row = recording(of: sermon, includingRemoved: true) ?? SermonRecording(sessionUID: sermon.uid)
            if row.modelContext == nil { context.insert(row) }
            row.choiceJSON = json; row.removedAt = nil
            row.updatedAt = max(Date.now, row.updatedAt.addingTimeInterval(0.001))
            log("sermon-recording-set", sermon.uid, choice.link)
            try context.save()
            return row
        } catch { context.rollback(); throw error }
    }
    func nudgeRecording(_ sermon: SermonSession, by seconds: Double) throws {
        guard seconds.isFinite, let row = recording(of: sermon), var c = row.choice else { throw Problem.message("Choose a recording first") }
        c.startsAt += seconds
        _ = try setRecording(sermon, choice: c)
    }
    func removeRecording(_ sermon: SermonSession) throws { try recordingRemoval(sermon, restore: false) }
    func restoreRecording(_ sermon: SermonSession) throws { try recordingRemoval(sermon, restore: true) }
    private func recordingRemoval(_ sermon: SermonSession, restore: Bool) throws {
        guard let row = recording(of: sermon, includingRemoved: true) else { throw Problem.message("That sermon has no recording") }
        guard !restore || row.choice != nil else { throw Problem.message("That recording cannot be read") }
        try saveWaiting()
        do {
            row.removedAt = restore ? nil : .now
            row.updatedAt = max(Date.now, row.updatedAt.addingTimeInterval(0.001))
            log(restore ? "sermon-recording-restored" : "sermon-recording-removed", sermon.uid, "")
            try context.save()
        } catch { context.rollback(); throw error }
    }
    func listeningSpans(of sessionUID: String) -> [ListeningSpan] {
        SermonRecordingArchive.uniqueSpans(fetch(ListeningSpan.self, #Predicate { $0.sessionUID == sessionUID }))
    }
    /// Value-only input to the moment rule, including starts on other recordings/sermons.
    func listeningMomentEdges() -> [ListeningMoments.Edge] {
        SermonRecordingArchive.uniqueSpans(fetch(ListeningSpan.self)).map(ListeningMoments.edge)
    }
    @discardableResult
    func startListening(sessionUID: String, recordingUID: String, seconds: Double, rate: Double, at: Date = .now) throws -> ListeningSpan {
        guard seconds.isFinite, seconds >= 0, rate.isFinite, rate > 0, at.timeIntervalSince1970.isFinite,
              let sermon = sermon(sessionUID), let recording = recording(of: sermon), SermonRecordings.sourceUID(recording) == recordingUID else {
            throw Problem.message("That recording cannot start playing")
        }
        try saveWaiting()
        let row = ListeningSpan(sessionUID: sessionUID, recordingUID: recordingUID, edge: "start", at: at, seconds: seconds, rate: rate, device: device)
        do { context.insert(row); try context.save(); return row } catch { context.rollback(); throw error }
    }
    func endListening(startUID: String, seconds: Double, at: Date = .now) throws {
        let starts = fetch(ListeningSpan.self, #Predicate { $0.uid == startUID })
        guard let start = SermonRecordingArchive.uniqueSpans(starts).first, start.edge == "start",
              seconds.isFinite, seconds >= 0, at >= start.at, at.timeIntervalSince1970.isFinite else { throw Problem.message("That playing span cannot end") }
        let endUID = "end/" + startUID
        guard fetch(ListeningSpan.self, #Predicate { $0.uid == endUID }).isEmpty else { return }
        try saveWaiting()
        let end = ListeningSpan(uid: endUID, sessionUID: start.sessionUID, recordingUID: start.recordingUID,
                                edge: "end", spanUID: startUID, at: at, seconds: seconds, rate: start.rate, device: start.device)
        do { context.insert(end); try context.save() } catch { context.rollback(); throw error }
    }
}

/// The playback lifecycle is testable without AVPlayer. Stop is idempotent; failed end writes
/// retain the start so the next callback can retry. Seeks and speed changes split trajectories.
@MainActor
final class ListeningPlayback {
    let study: StudyContextAccess
    let sessionUID: String
    let recordingUID: String
    private(set) var startUID: String?
    private var startID: PersistentIdentifier?
    init(study: StudyContextAccess, sessionUID: String, recordingUID: String) {
        self.study = study; self.sessionUID = sessionUID; self.recordingUID = recordingUID
    }
    @discardableResult func play(seconds: Double, rate: Double, at: Date = .now) throws -> Bool {
        guard startUID == nil else { return false }
        return try study.withActions { actions in
            let row = try actions.startListening(sessionUID: sessionUID, recordingUID: recordingUID, seconds: seconds, rate: rate, at: at)
            startUID = row.uid; startID = row.persistentModelID
            return true
        } ?? false
    }
    @discardableResult func stop(seconds: Double, at: Date = .now) throws -> Bool {
        guard let uid = startUID else { return false }
        let written = try study.withActions { actions in
            let rows = try actions.context.fetch(FetchDescriptor<ListeningSpan>(predicate: #Predicate { $0.uid == uid }))
            // A reset/restore may reuse the UID. Its replacement is not our open start.
            guard rows.contains(where: { $0.persistentModelID == startID && $0.sessionUID == sessionUID && $0.recordingUID == recordingUID }) else { return false }
            try actions.endListening(startUID: uid, seconds: seconds, at: at)
            return true
        } ?? false
        startUID = nil; startID = nil
        return written
    }
    func change(from seconds: Double, to newSeconds: Double, rate: Double, at: Date = .now) throws {
        guard startUID != nil else { return }
        guard try stop(seconds: seconds, at: at) else { return }
        try play(seconds: newSeconds, rate: rate, at: at)
    }
}

/// Source generations reject stale completions; requested playback survives buffering, while
/// pause/background/Close cancel it even before an initial asynchronous seek has completed.
struct ListeningPlaybackIntent {
    private var generation = 0
    private(set) var wantsPlay = false
    mutating func beginSource(play: Bool) -> Int { generation += 1; wantsPlay = play; return generation }
    mutating func request(play: Bool) { wantsPlay = play }
    func allowsPlay(after ticket: Int) -> Bool { ticket == generation && wantsPlay }
}

/// Initial positioning and every later skip/scrub share this ticket. An obsolete seek's
/// completion (including cleanup) cannot change a newer seek's playback state.
struct ListeningSeekGeneration {
    private var current = UUID()
    mutating func begin() -> UUID { current = UUID(); return current }
    mutating func invalidate() { current = UUID() }
    func isCurrent(_ ticket: UUID) -> Bool { current == ticket }
}
