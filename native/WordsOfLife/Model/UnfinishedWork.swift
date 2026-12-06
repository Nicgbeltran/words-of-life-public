import CryptoKit
import Foundation
import SwiftData

// Unfinished work in the synced study (the newcomer walkthrough's idea 45, docs/native-plan.md
// "Moving between the Mac and the iPad"). A note being typed and a drawing being written were kept
// only on the device writing them (the unsaved note in its preferences, the ink in a recovery file,
// DrawingRecovery.swift), so Sunday's half-written page never reached the Mac. Now each device also
// keeps a copy of what it hasn't saved in the study itself, which iCloud carries to the others:
//
// - **One writer per record.** CloudKit keeps the last write of a record, so a record two devices
//   both changed would lose one device's words. A `WorkInProgress` is written only by the device
//   that made it (`deviceID`); taking it up on another device makes a record of that device's own
//   that names the one it continues (`continuedFrom`, and the version, `continuedFromAt`). Two
//   devices writing the same note keep two records, and both sets of words.
// - **Not a write per stroke.** The local recovery copies stay as they were (every keystroke for
//   words; DrawingCheckpoint's clock for ink, a second after writing pauses), the backstop on this
//   device. The synced copy follows them on its own clock (`WorkClock`): ten seconds after the first
//   change (a quick note saved at once never syncs as unfinished), then at most once a minute, and
//   at once when the app leaves the foreground. A minute of ink is the most another device can miss.
// - **The revision it was written from** is kept (`baseRevision`, and the editor's state as a whole),
//   so saving it on another device after the note moved on there makes a second version beside the
//   other, as an edit on two devices always has (StudyActions.edit, stale-edit rejection): nothing
//   is overwritten.
// - **Done** when it's saved in the study, closed or discarded on purpose, or taken up elsewhere with
//   nothing newer here: the record stays (so a device that was off can tell it was taken up) with its
//   words and ink cleared, since they're in the study or on the other device.

/// Unfinished work: a note with words not yet saved, a drawing being written, or both, as one
/// device last copied it. Kept by the device that wrote it; never changed by another.
@Model
final class WorkInProgress {
    /// A new one for each piece of work (a note opened and written until it's saved).
    var uid: String = ""
    /// The device that writes this record (Device.id), and its name for the offer ("iPad").
    var deviceID: String = ""
    var device: String = ""
    /// The window it was written in (its unsaved-note slot).
    var slot: Int = 0
    /// "open" while there's work in it; "done" once saved, closed, or taken up elsewhere.
    var state: String = "done"
    /// The editor as it was (AppModel.Editing as JSON): the note, the words it's on, the words
    /// written, the revision they were written from, filing chosen for a new note.
    @Attribute(.allowsCloudEncryption) var editingJSON: String = ""
    /// The note it changes (nil: a new note), and the revision its words were written from.
    var noteUID: String?
    var baseRevision: String?
    /// "Romans 8:28" and the start of the words, for the offer.
    @Attribute(.allowsCloudEncryption) var reference: String = ""
    @Attribute(.allowsCloudEncryption) var excerpt: String = ""
    /// Whether the words differ from the note as saved.
    var typed: Bool = false
    /// The drawing being written, in the study's drawing format (empty for none), and the drawing
    /// in the note it replaces, if it's an edit of one.
    @Attribute(.externalStorage) var ink: Data = Data()
    var inkReplacing: String?
    /// Marks, words/provenance, the original baseline and comparison requirements. Kept as an
    /// asset like ink so a fully marked page does not grow CloudKit's inline record without bound.
    @Attribute(.externalStorage) var markStateData: Data?
    /// Zero is an old record; one requires the mark asset before continuation can acknowledge it.
    var markStateVersion: Int = 0
    var strokes: Int = 0
    /// What's in it, so two copies can be told the same without comparing them whole.
    var contentHash: String = ""
    /// Taken up from another record (another device's, or this device's from before): its uid,
    /// and that record's `updatedAt` when it was taken.
    var continuedFrom: String?
    var continuedFromAt: Date?
    /// Acknowledges a complete source payload, including mark metadata; older consumers omit it.
    var continuedFromHash: String?
    /// The piece of work it holds, the same on every device that takes it up (the editor's
    /// `workLineage`; nil in an older version's record, whose own uid stands for it). With
    /// `noteUID`, kept once the work is done, it says which note a new note's work was saved as.
    var lineage: String?
    var startedAt: Date = Date.now
    var updatedAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), deviceID: String, device: String, slot: Int) {
        self.uid = uid
        self.deviceID = deviceID
        self.device = device
        self.slot = slot
    }

    var isOpen: Bool { state == "open" }
    var hasInk: Bool { !ink.isEmpty }
    var hasWork: Bool { isOpen && (typed || hasInk) }

    var editing: AppModel.Editing? {
        try? JSONDecoder().decode(AppModel.Editing.self, from: Data(editingJSON.utf8))
    }

    var drawing: DrawingData? { hasInk ? try? DrawingFormat.decode(ink) : nil }
    var markState: DrawingMarkState? {
        markStateData.flatMap { (data: Data) in try? JSONDecoder().decode(DrawingMarkState.self, from: data) }
    }
    var requiresMarkState: Bool { markStateVersion > 0 || markStateData != nil }

    /// "handwriting and words", "handwriting", "words": what's in it, for the offer.
    var kindWords: String {
        switch (hasInk, typed) {
        case (true, true): "handwriting and typed words"
        case (true, false): "handwriting"
        default: "typed words"
        }
    }
}

/// What a window has that isn't saved in the study, ready to be copied into a WorkInProgress.
struct WorkPayload: Equatable {
    var editing: AppModel.Editing
    var typed: Bool
    var ink: Data
    var inkReplacing: String?
    var strokes: Int
    var hash: String
    var markStateData: Data? = nil

    /// Made from the editor and the drawing box's latest recovery copy (DrawingCheckpoint's file).
    /// Nil when there's nothing unsaved. Run off the main thread for a long page.
    static func make(editing: AppModel.Editing?, checkpoint: Data?) -> WorkPayload? {
        let copy = checkpoint.flatMap { data -> DrawingCheckpoint? in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try? decoder.decode(DrawingCheckpoint.self, from: data)
        }
        guard let e = editing ?? copy?.editing else { return nil }
        let typed = e.body != e.original
        let ink = copy.flatMap { try? DrawingFormat.encode($0.drawing) } ?? Data()
        guard typed || !ink.isEmpty else { return nil }
        let state = copy.flatMap { (checkpoint: DrawingCheckpoint) in DrawingMarkState(checkpoint) }
        let markData: Data?
        if let state {
            guard let data = try? state.encoded() else { return nil }
            markData = data
        } else { markData = nil }
        return WorkPayload(editing: e, typed: typed, ink: ink, inkReplacing: copy?.replacing, strokes: copy?.drawing.strokes.count ?? 0,
                           hash: Unfinished.fingerprint(editing: e, ink: ink, replacing: copy?.replacing, markStateData: markData), markStateData: markData)
    }
}

/// When the synced copy of unfinished work is written (see the top of this file): ten seconds after
/// the first change it doesn't hold, and no sooner than a minute after the last copy.
struct WorkClock: Equatable {
    static let first: TimeInterval = 10
    static let gap: TimeInterval = 60

    private(set) var pendingSince: Date?
    private(set) var lastWrite: Date?

    var pending: Bool { pendingSince != nil }

    mutating func changed(at now: Date) {
        if pendingSince == nil { pendingSince = now }
    }

    func delay(now: Date) -> TimeInterval? {
        guard let pendingSince else { return nil }
        var due = pendingSince.addingTimeInterval(Self.first)
        if let lastWrite { due = max(due, lastWrite.addingTimeInterval(Self.gap)) }
        return max(0, due.timeIntervalSince(now))
    }

    /// A copy of the work as it was at `startedAt` was written: changes since then still wait.
    mutating func wrote(startedAt: Date, changedSince: Bool = false) {
        lastWrite = startedAt
        pendingSince = changedSince ? startedAt : nil
    }

    mutating func reset() {
        pendingSince = nil
    }
}

/// Which records to offer and which have been taken up (pure, so two stores standing in for two
/// devices can be checked without CloudKit).
enum Unfinished {
    static func fingerprint(editing e: AppModel.Editing, ink: Data, replacing: String? = nil, markStateData: Data? = nil) -> String {
        var hasher = SHA256()
        hasher.update(data: Data((e.noteUID ?? "new:\(e.anchor.resource)|\(e.anchor.book)|\(e.anchor.chapter)|\(e.anchor.start)|\(e.anchor.startOffset)").utf8))
        hasher.update(data: Data([0]))
        if let run = e.workflowRunUID, let step = e.workflowStepID {
            hasher.update(data: Data("workflow:\(run)/\(step)".utf8)); hasher.update(data: Data([0]))
        }
        hasher.update(data: Data(e.body.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: ink)
        if let markStateData {
            hasher.update(data: Data("\0drawing-marks-v1\0".utf8))
            hasher.update(data: Data((replacing ?? "").utf8))
            hasher.update(data: Data([0]))
            hasher.update(data: markStateData)
        }
        // Preserve old fingerprints when there was no mark metadata at all.
        return hasher.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The record that took `record` up as it is now (or later), if any: one that names it, from
    /// this version of it or a newer one.
    static func takenUp(_ record: WorkInProgress, among records: [WorkInProgress]) -> WorkInProgress? {
        records.first { (candidate: WorkInProgress) in
            candidate.uid != record.uid && candidate.continuedFrom == record.uid
                && (candidate.continuedFromAt ?? .distantPast) >= record.updatedAt
                && (!record.requiresMarkState || candidate.continuedFromHash == record.contentHash)
        }
    }

    /// Work to offer on this device, newest first: open records with something in them that no
    /// record has taken up as they now are, and that aren't in hand here (`inHand`: the records
    /// this device's windows are writing). This device's own records left open with nothing in
    /// hand (the app stopped and its recovery copy didn't come back) are offered too, so they're
    /// never lost. `dismissed`: "uid@time" of versions put aside with Not now.
    static func offers(_ records: [WorkInProgress], inHand: Set<String>, dismissed: Set<String> = []) -> [WorkInProgress] {
        records.filter { r in
            r.hasWork && !inHand.contains(r.uid) && takenUp(r, among: records) == nil && !dismissed.contains(key(r))
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    static func key(_ r: WorkInProgress) -> String { "\(r.uid)@\(Int(r.updatedAt.timeIntervalSince1970))" }
}

extension StudyActions {
    func work(_ uid: String) -> WorkInProgress? { fetch(WorkInProgress.self, #Predicate { $0.uid == uid }).first }

    func unfinishedWork() -> [WorkInProgress] { fetch(WorkInProgress.self) }

    /// Writes this device's copy of its unfinished work (made if need be). Only the device named
    /// in a record ever writes it.
    @discardableResult
    func keepWork(_ payload: WorkPayload, uid: String, deviceID: String, slot: Int,
                  continuedFrom: (uid: String, at: Date)? = nil, continuedFromHash: String? = nil,
                  at now: Date = .now) throws -> WorkInProgress {
        try requireHistoryNow()

        let record: WorkInProgress
        if let existing = work(uid) {
            guard existing.deviceID == deviceID else { throw Problem.message("Another device’s unfinished work is never changed here") }
            record = existing
        } else {
            record = WorkInProgress(uid: uid, deviceID: deviceID, device: device, slot: slot)
            record.startedAt = now
            if let continuedFrom {
                record.continuedFrom = continuedFrom.uid
                record.continuedFromAt = continuedFrom.at
                record.continuedFromHash = continuedFromHash
            }
            context.insert(record)
        }
        let e = payload.editing
        record.state = "open"
        record.editingJSON = Self.json(e)
        record.noteUID = e.noteUID
        record.baseRevision = e.baseUID
        record.lineage = e.workLineage
        record.reference = sermonWorkReference(e) ?? e.anchor.reference  // a sermon's page by its sermon (SermonResume.swift)
        record.excerpt = Self.excerpt(e.body)
        record.typed = payload.typed
        if record.ink != payload.ink { record.ink = payload.ink }
        record.inkReplacing = payload.inkReplacing
        if record.markStateData != payload.markStateData { record.markStateData = payload.markStateData }
        record.markStateVersion = payload.markStateData == nil ? 0 : (payload.markStateData.flatMap { try? JSONDecoder().decode(DrawingMarkState.self, from: $0) }?.leafUID == nil ? 1 : 2)
        record.strokes = payload.strokes
        record.contentHash = payload.hash
        record.updatedAt = now
        try context.save()
        return record
    }

    /// The work is in the study now, was closed on purpose, or was taken up elsewhere: the record
    /// stays (another device can still tell it was taken up), its words and ink cleared.
    func finishWork(_ uid: String, deviceID: String, at now: Date = .now) throws {
        try requireHistoryNow()

        guard let record = work(uid), record.deviceID == deviceID, record.isOpen else { return }
        record.state = "done"
        record.editingJSON = ""
        record.excerpt = ""
        record.typed = false
        record.ink = Data()
        record.inkReplacing = nil
        record.markStateData = nil
        record.markStateVersion = 0
        record.strokes = 0
        record.updatedAt = now
        try context.save()
    }

    /// A new note made from this device's work: its record names the note from then on (finishing
    /// it keeps the name), so another device saving the same work saves into it. `updatedAt` stays
    /// as it was: moving it on would make a record that was taken up look newer than its taker.
    func workSaved(as noteUID: String, uid: String, deviceID: String) throws {
        try requireHistoryNow()

        guard let record = work(uid), record.deviceID == deviceID, record.noteUID != noteUID else { return }
        record.noteUID = noteUID
        try context.save()
    }

    /// The note a new note's work (`lineage`) was saved as already, here or on another device that
    /// had it: a record of that work names it, on the same words, not in Trash. The oldest, when
    /// two devices each saved one before they synced (wol-1014-legacy-continue-two-notes).
    func noteSaved(fromWork lineage: String, on anchor: Anchor) -> Note? {
        unfinishedWork().filter { ($0.lineage ?? $0.uid) == lineage }
            .compactMap { record in record.noteUID.flatMap { self.note($0) } }
            .filter { $0.deletedAt == nil && $0.anchor.sameWords(anchor) }
            .min { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }

    /// This device's finished records older than `days` go (they're empty; another device has had
    /// that long to see them). Never another device's.
    func pruneWork(deviceID: String, olderThan days: Double = 120, now: Date = .now) {
        let before = now.addingTimeInterval(-days * 86_400)
        let old = fetch(WorkInProgress.self, #Predicate { $0.deviceID == deviceID && $0.state == "done" && $0.updatedAt < before })
        guard !old.isEmpty else { return }
        for record in old { context.delete(record) }
        try? context.save()
    }

    static func json(_ e: AppModel.Editing) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(e)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// The first line of the words, without drawing links, for the offer.
    static func excerpt(_ body: String) -> String {
        let words = DrawingFormat.placeholders(in: body)
            .replacingOccurrences(of: #"\[✎ drawing \d+\]"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return words.count > 90 ? String(words.prefix(89)) + "…" : words
    }
}

/// One window's part in keeping its unfinished work (AppModel.continuity), and in offering the
/// reading places other devices left (ReadingAcrossDevices.swift).
@MainActor
final class Continuity {
    /// Set once the app keeps work for this window (`startKeepingWork`); tests' models don't.
    var keepsWork = false
    /// Where the drawing box's recovery copies are (the store's folder; a test's own folder).
    var folder = Store.folder
    /// The record this window's unfinished work goes into (nil until the first copy).
    var workUID: String?
    var clock = WorkClock()
    var task: Task<Void, Never>?
    /// The drawing box's latest recovery copy in this window (DrawingCheckpoint's file).
    var ink: Data?
    /// The record this window's work was taken up from, and its version then.
    var continuedFrom: (uid: String, at: Date)?
    var continuedFromHash: String?
    /// The app isn't in front (it may be suspended): copies are written at once.
    var inBackground = false
    /// Bumped when the work finishes: a copy being made meanwhile isn't written.
    var generation = 0
    var making = false
    /// Reading places: set once the app records them for this window (tests' models don't).
    var keepsPlaces = false
    /// The chapter on screen and since when, and its write waiting.
    var placeTask: Task<Void, Never>?
    var shownSince: (place: AppModel.Location, at: Date)?
    /// When the app last came to the front (or launched): places from other devices are offered
    /// for a while after, never while it's in use.
    var activeSince = Date()
    static let offerWindow: TimeInterval = 120
    /// The readiness page's count of drawings still arriving, by the study's revision.
    var missingDrawings: (revision: Int, count: Int)?
    /// The sermon you're in and since when, and its visit's write waiting (SermonResume.swift).
    var sermonSince: (uid: String, at: Date)?
    var sermonTask: Task<Void, Never>?
}

/// The windows' models open now, so one window can tell which work another is writing.
@MainActor
enum OpenWindows {
    static var models: [Int: WeakModel] = [:]
    static var inHand: Set<String> { Set(models.values.compactMap { $0.value?.continuity.workUID }) }
}

/// A window's model, held weakly (OpenWindows).
@MainActor
struct WeakModel {
    weak var value: AppModel?
}

extension AppModel {
    /// Versions put aside on this device (Not now, and a legacy Continue's marker), as "uid@time":
    /// until lane ni-fixes (W1-35) one list cut at 50, so the 51st pushed a continued draft out and
    /// it was offered again. Read only to move it to `consumedWorkKey`, then removed.
    static let dismissedWorkKey = "dismissedWork"
    /// The same versions with no cap: an entry goes once its draft, as it was put aside, isn't here
    /// any more (`keepConsumedWork`), so the list never outgrows the drafts.
    static let consumedWorkKey = "consumedWork"

    /// At launch (after the unsaved note and the drawing are reopened) and as another window
    /// opens: this window's work is copied into the study from now on, the record this device left
    /// open for the same note is picked up again, own records whose words are saved already are
    /// done, and one taken up elsewhere with nothing newer here is let go.
    func startKeepingWork() {
        continuity.keepsWork = true
        OpenWindows.models[slot] = WeakModel(value: self)
        continuity.ink = try? Data(contentsOf: DrawingCheckpoint.url(in: continuity.folder, slot: slot))
        DrawingCheckpoint.observers[slot] = { [weak self] data in self?.inkKept(data) }
        maintenanceActions.pruneWork(deviceID: Device.id)
        keepConsumedWork()
        let here = WorkPayload.make(editing: editing, checkpoint: continuity.ink)
        let mine = actions.unfinishedWork().filter { $0.deviceID == Device.id && $0.slot == slot && $0.isOpen }
            .sorted { $0.updatedAt > $1.updatedAt }
        for record in mine where record.uid != continuity.workUID {
            if let here, continuity.workUID == nil, record.editing?.id == here.editing.id {
                continuity.workUID = record.uid
                continuity.continuedFrom = record.continuedFrom.map { ($0, record.continuedFromAt ?? record.updatedAt) }
                continuity.continuedFromHash = record.continuedFromHash
                // Kept unsaved by an older version: the work is its record's (another device that
                // took it up has the same identity, so saving it here goes into the same note).
                if var e = editing, e.noteUID == nil, e.workflowRunUID == nil, e.workLineage == nil, e.id == here.editing.id {
                    e.workLineage = record.lineage ?? record.uid
                    editing = e
                }
            } else if isSaved(record) {
                try? maintenanceActions.finishWork(record.uid, deviceID: Device.id)
            }
        }
        reconcileWork()
        workChanged()
    }

    /// Its words are what the note now says and it has no ink: saved, though its record missed it
    /// (the app stopped between the two).
    private func isSaved(_ record: WorkInProgress) -> Bool {
        guard !record.hasInk, let e = record.editing, let uid = e.noteUID else { return false }
        return actions.heads(of: uid).contains { $0.body == e.body.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// The recovery copy of this window's drawing was written (`data`) or let go (nil).
    func inkKept(_ data: Data?) {
        continuity.ink = data
        workChanged()
    }

    /// The editor's words or the drawing changed: a copy goes to the study on the clock, or the
    /// work is finished when nothing is left unsaved.
    func workChanged(now: Date = .now) {
        guard continuity.keepsWork else { return }
        let typed = editing.map { $0.body != $0.original } ?? false
        guard typed || continuity.ink != nil else {
            if continuity.workUID != nil || continuity.clock.pending { finishWork() }
            return
        }
        continuity.clock.changed(at: now)
        if continuity.inBackground {
            writeWork(atOnce: true)
        } else {
            scheduleWork()
        }
    }

    private func scheduleWork() {
        guard continuity.task == nil, let delay = continuity.clock.delay(now: .now) else { return }
        continuity.task = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            self.continuity.task = nil
            self.writeWork()
        }
    }

    /// The window stopped being active (`suspending`: the app went to the background and may be
    /// suspended) or came back. Leaving, what's waiting is written at once, and while in the
    /// background every change is; coming back, work taken up elsewhere meanwhile is let go, and
    /// other devices' places may be offered again for a while.
    func sceneChanged(active: Bool, suspending: Bool = false) {
        continuity.inBackground = !active && suspending
        if active {
            continuity.activeSince = .now
            reconcileWork()
            // Writing on the page whose save failed is kept again (StrokeOps).
            pageWritingSession.ops?.retryUnsaved()
            // The banner looks again, and nothing else: a bump of `revision` here rebuilt the page's
            // writing, the sidebar and the sermon cards on every return to the app (lane speed-audit).
            continuityRevision += 1
        } else {
            // Writing on the page waiting to be kept is kept before the app may be suspended.
            drainPageWriting()
            if continuity.clock.pending { writeWork(atOnce: true) }
            flushPlace()
        }
    }

    /// Copies the work into this device's record. The page is encoded off the main thread, except
    /// `atOnce` (leaving the foreground, or taking work up), which does it now.
    func writeWork(atOnce: Bool = false) {
        guard continuity.keepsWork else { return }
        let started = Date.now, generation = continuity.generation
        let (e, ink) = (editing, continuity.ink)
        if atOnce {
            continuity.task?.cancel()
            continuity.task = nil
            record(WorkPayload.make(editing: e, checkpoint: ink), from: (e, ink), started: started, generation: generation)
            return
        }
        guard !continuity.making else { return scheduleWork() }
        continuity.making = true
        Task { [weak self] in
            let payload = await Task.detached(priority: .utility) { WorkPayload.make(editing: e, checkpoint: ink) }.value
            guard let self else { return }
            self.continuity.making = false
            self.record(payload, from: (e, ink), started: started, generation: generation)
        }
    }

    private func record(_ payload: WorkPayload?, from made: (editing: Editing?, ink: Data?), started: Date, generation: Int) {
        // Finished (saved, closed, taken up) while the copy was being made: nothing to keep.
        guard generation == continuity.generation else { return }
        guard let payload else { return finishWork() }
        let uid = continuity.workUID ?? UUID().uuidString.lowercased()
        let changedSince = editing != made.editing || continuity.ink != made.ink
        do {
            try maintenanceActions.keepWork(payload, uid: uid, deviceID: Device.id, slot: slot, continuedFrom: continuity.continuedFrom, continuedFromHash: continuity.continuedFromHash, at: started)
            continuity.workUID = uid
            continuity.clock.wrote(startedAt: started, changedSince: changedSince)
        } catch {
            Store.log.error("Unfinished work not kept in the study: \(error.localizedDescription, privacy: .public)")
            continuity.clock.wrote(startedAt: started, changedSince: true)
        }
        if continuity.clock.pending { scheduleWork() }
    }

    /// Nothing is left unsaved here: this window's record is done.
    func finishWork() {
        continuity.task?.cancel()
        continuity.task = nil
        continuity.clock.reset()
        continuity.generation += 1
        let uid = continuity.workUID
        continuity.workUID = nil
        continuity.continuedFrom = nil
        continuity.continuedFromHash = nil
        guard let uid else { return }
        do { try maintenanceActions.finishWork(uid, deviceID: Device.id) } catch {
            Store.log.error("Unfinished work not marked done: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Offered from another device

    /// Versions put aside here (`consumedWorkKey`), the old capped list moved over first.
    var dismissedWork: Set<String> {
        movePutAsideWork()
        return Set(defaults.stringArray(forKey: Self.consumedWorkKey) ?? [])
    }

    /// The old capped list into the uncapped one, through this window's defaults (never .standard:
    /// a scratch run must not move his real preferences): every entry copied, the new key written
    /// before the old one is removed; with no old key it does nothing, so it runs any number of times.
    private func movePutAsideWork() {
        guard let old = defaults.stringArray(forKey: Self.dismissedWorkKey) else { return }
        let kept = defaults.stringArray(forKey: Self.consumedWorkKey) ?? []
        defaults.set(kept + old.filter { !kept.contains($0) }, forKey: Self.consumedWorkKey)
        guard Set(defaults.stringArray(forKey: Self.consumedWorkKey) ?? []).isSuperset(of: old) else { return }
        defaults.removeObject(forKey: Self.dismissedWorkKey)
    }

    /// At launch: only entries naming a draft that's here, as it was put aside, stay (a draft
    /// changed since is offered again anyway; one gone needs nothing).
    func keepConsumedWork() {
        movePutAsideWork()
        guard let entries = defaults.stringArray(forKey: Self.consumedWorkKey), !entries.isEmpty else { return }
        let here = Set(actions.unfinishedWork().map(Unfinished.key))
        let kept = entries.filter(here.contains)
        if kept != entries { defaults.set(kept, forKey: Self.consumedWorkKey) }
    }

    /// Unfinished work to offer here (another device's, or this one's left with nothing in hand).
    func workOffers() -> [WorkInProgress] {
        _ = revision
        let inHand = OpenWindows.inHand.union([continuity.workUID].compactMap { $0 })
        return Unfinished.offers(actions.unfinishedWork(), inHand: inHand, dismissed: dismissedWork)
    }

    /// Not now: this version isn't offered again here (a newer one from that device is).
    func setAside(_ record: WorkInProgress) {
        let key = Unfinished.key(record)
        movePutAsideWork()
        var kept = defaults.stringArray(forKey: Self.consumedWorkKey) ?? []
        if !kept.contains(key) { kept.insert(key, at: 0) }
        defaults.set(kept, forKey: Self.consumedWorkKey)
        revision += 1
    }

    /// "on the iPad", "on this Mac".
    static func whose(_ record: WorkInProgress) -> String {
        record.deviceID == Device.id ? "on this \(Device.kind)" : "on \(Device.phrase(record.device))"
    }

    /// Continue: the note opens in the editor as it was there, the drawing box with its page.
    /// Only complete payloads publish a takeover: an older ink sender may have marks solely in
    /// its local checkpoint, so it must retain that copy until updated.
    @discardableResult
    func takeUp(_ record: WorkInProgress) -> Bool {
        // Continue accepts new writing; it is not a replay of this window's pending work.
        guard historyReturnToNow(), drainPageWritingChecked() else { return false }
        guard record.hasWork, var e = record.editing else {
            problem = "That unfinished note can’t be read here (it may still be arriving from iCloud)."
            return false
        }
        if let uid = e.noteUID, actions.note(uid) == nil {
            problem = "The note it belongs to hasn’t arrived from iCloud yet. Try again in a moment."
            return false
        }
        // A page of a sermon: the sermon has to be here to save it into (SermonResume.swift).
        let sermon = SermonRecord.sermonUID(of: e.anchor.resource)
        if let sermon, actions.sermon(sermon) == nil {
            // A journal day's record is the same on every device (its uid is the day): made here when it
            // hasn't arrived, so the page has its day to be saved into (JournalDays.swift).
            guard let day = JournalDays.day(of: sermon), (try? actions.ensureJournalDay(day)) != nil else {
                problem = JournalDays.isJournal(sermon) ? "The journal day it belongs to can’t be opened here yet. Try again in a moment."
                    : "The sermon it belongs to hasn’t arrived from iCloud yet. Try again in a moment."
                return false
            }
        }
        let page = record.drawing
        if record.hasInk, page == nil {
            problem = "The handwriting in it can’t be read here yet (it may still be arriving from iCloud)."
            return false
        }
        let marks = record.markState
        let legacyInk = record.hasInk && !record.requiresMarkState
        if record.requiresMarkState {
            guard let marks, record.markStateVersion <= 2 else {
                problem = "The page’s marks can’t be read here yet (they may still be arriving from iCloud). The original recovery copy is kept."
                return false
            }
            // A delayed asset or mixed sync revision must not acknowledge an incomplete source.
            guard let metadata = try? marks.encoded(),
                  Unfinished.fingerprint(editing: e, ink: record.ink, replacing: record.inkReplacing, markStateData: metadata) == record.contentHash else {
                problem = "The complete page is still arriving from iCloud. Try Continue again in a moment."
                return false
            }
        }
        // A leaf never has two live boxes (lane leaf-tabs): one being written in another window keeps it.
        if page != nil, let leaf = marks?.leafUID, let other = BoxTabState.writer(of: leaf), other !== self {
            problem = "That page is being written in another window. Finish it there first (Done)."
            return false
        }
        guard canReplaceEditor() else { return false }
        // Its base stays the revision it was written from: if the note was saved since (on any
        // device), saving this makes a second version beside that one, never over it.
        if let uid = e.noteUID, let base = e.baseUID {
            e.original = actions.revisions(of: uid).first { $0.uid == base }?.body ?? ""
        }
        // The work keeps its identity here (an older version's record has none: its uid stands for
        // it), so a new note saved here and the one saved there are one note, in two versions.
        if e.workLineage == nil { e.workLineage = record.lineage ?? record.uid }
        finishWork()  // this window had nothing unsaved (canReplaceEditor)
        if !legacyInk {
            continuity.continuedFrom = (record.uid, record.updatedAt)
            continuity.continuedFromHash = record.contentHash
        } // finishWork cleared these; do not let a legacy sender mistake an ink-only copy for a takeover.
        if let page, let data = try? DrawingCheckpoint(editing: e, replacing: record.inkReplacing, drawing: page, savedAt: .now,
                                                      questions: marks?.questions, questionsBaseline: marks?.baseline,
                                                      questionsNeedingComparison: marks?.needingComparison, leafNoteUID: marks?.leafNoteUID, leafUID: marks?.leafUID, pageUID: marks?.pageUID,
                                                      leafBaseline: marks?.leafBaseline, leafReplacements: marks?.leafReplacements, leafCanvasSnapshot: marks?.leafCanvasSnapshot, legacyOnly: marks?.legacyOnly).encoded() {
            // Its recovery copy on this device at once: this device holds the ink now.
            try? DrawingCheckpoint.write(data, in: continuity.folder, slot: slot)
            continuity.ink = data
        }
        if e.anchor.resource == StudyBible.id, library.chapter(e.anchor.book, e.anchor.chapter) != nil {
            if location != Location(book: e.anchor.book, chapter: e.anchor.chapter) {
                location = Location(book: e.anchor.book, chapter: e.anchor.chapter)
            }
            selection = Selection(start: e.anchor.start, end: e.anchor.end, startOffset: e.anchor.startOffset, endOffset: e.anchor.endOffset)
            revealToken += 1
        }
        showingToday = false
        // Its page beside the writing. Never for a journal day's page: that is no sermon to be in.
        if let sermon, !JournalDays.isJournal(sermon), actions.sermon(sermon)?.deletedAt == nil { enterSermon(sermon) }
        editing = e
        column = .detail
        if let page {
            var request = DrawingRequest(replacing: record.inkReplacing, initial: page, questions: marks?.questions,
                                         questionsBaseline: marks?.baseline, questionsNeedingComparison: marks?.needingComparison, leafUID: marks?.leafUID, pageUID: marks?.pageUID,
                                         leafBaseline: WritingElement.decode(marks?.leafBaseline ?? Data()), leafReplacements: marks?.leafReplacements ?? [:], leafNoteUID: marks?.leafNoteUID, leafCanvasSnapshot: marks?.leafCanvasSnapshot, legacyOnly: marks?.legacyOnly ?? false)
            request.recovery = DrawingRecoveryState(request: request.id, slot: slot)
            request.sermonUID = sermonFor(leafUID: marks?.leafUID, editing: e)
            if request.sermonUID != nil { request.leafEditingContext = e }
            request.leafTab = leafTabHost(for: request)  // lane leaf-tabs: one host a request
            drawing = request
            bringBoxTabForward(request)
        }
        // This device's copy at once; complete payloads also acknowledge the other device.
        continuity.clock.changed(at: .now)
        writeWork(atOnce: true)
        actions.log("work-continued", record.noteUID ?? record.uid, "\(record.reference) from \(record.device)")
        try? context.save()
        message = "Continuing the note you started \(Self.whose(record))"
        if legacyInk {
            setAside(record) // per-device uid@time preference, never a synced takeover marker
            message = "Continuing the note you started \(Self.whose(record)); \(Device.phrase(record.device)) keeps its copy until it’s updated."
        }
        changed()
        return true
    }

    /// Before a new note's first save: when the same work was saved as a note already (on another
    /// device that had it, or here), these words go into that note beside its words, as a second
    /// version, never as a second note (wol-1014-legacy-continue-two-notes). Words the same as one
    /// of its versions make no new one. True when it joined one: `save` then adds the filing chosen
    /// here (StudyActions.join).
    @discardableResult
    func joinSavedWork(_ e: inout Editing) -> Bool {
        guard e.noteUID == nil, e.workflowRunUID == nil, let lineage = e.workLineage,
              let note = actions.noteSaved(fromWork: lineage, on: e.anchor) else { return false }
        let words = e.body.trimmingCharacters(in: .whitespacesAndNewlines)
        e.noteUID = note.uid
        e.baseUID = actions.heads(of: note.uid).first { $0.body == words }?.uid
        e.otherHeads = []
        return true
    }

    /// A new note was saved from this window's work (`work`: its record when the save began): the
    /// record names it, for the other devices that have the work.
    func workSaved(_ e: Editing, was unsaved: String, work: String?) {
        guard e.id != unsaved, let note = e.noteUID, let work else { return }
        do { try maintenanceActions.workSaved(as: note, uid: work, deviceID: Device.id) } catch {
            Store.log.error("Unfinished work not linked to its note: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// This window's work, taken up on another device with nothing newer here than what was taken:
    /// let go here, with a word to say so. Work changed here since is kept: both go on, and
    /// whichever is saved second is a second version of the note, never written over the first.
    func reconcileWork() {
        guard continuity.keepsWork, let uid = continuity.workUID, let mine = actions.work(uid) else { return }
        guard let taker = Unfinished.takenUp(mine, among: actions.unfinishedWork()) else { return }
        let here = WorkPayload.make(editing: editing, checkpoint: continuity.ink)
        guard here == nil || here?.hash == mine.contentHash else { return }
        if let metadata = here?.markStateData {
            // A matching hash alone is insufficient while the source asset is absent (or from
            // another sync revision). Never release this device's only complete recovery copy.
            guard (1...2).contains(mine.markStateVersion), mine.markStateData == metadata,
                  taker.continuedFromHash == mine.contentHash else { return }
        }
        finishWork()
        if let e = editing, e.body != e.original || drawing != nil { editing = nil }
        if let request = drawing {
            finishDrawingRecovery(request)
            drawing = nil
        }
        DrawingCheckpoint.clear(in: continuity.folder, slot: slot)
        message = "You went on with “\(mine.reference)” \(Self.whose(taker)), so it’s closed here"
    }
}
