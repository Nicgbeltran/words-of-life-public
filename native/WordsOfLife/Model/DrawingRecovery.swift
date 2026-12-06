import Foundation
import Observation

/// Recovery belongs to one request in one window. View copies share its acknowledgement,
/// including after a successful Done has removed the request from the model.
@Observable
final class DrawingRecoveryState: Equatable {
    let request: UUID
    let slot: Int
    private(set) var pending = true

    init(request: UUID, slot: Int) { self.request = request; self.slot = slot }

    func belongs(to request: UUID, slot: Int) -> Bool { self.request == request && self.slot == slot }

    func finish(request: UUID, slot: Int) {
        guard belongs(to: request, slot: slot) else { return }
        pending = false
    }

    static func == (lhs: DrawingRecoveryState, rhs: DrawingRecoveryState) -> Bool { lhs === rhs }
}

/// The complete mark state of an unfinished page, independent of its larger ink asset.
/// Nil fields retain the older checkpoint semantics; an empty baseline is a known empty baseline.
struct DrawingMarkState: Codable, Equatable {
    var questions: [QuestionMark]?
    var baseline: [QuestionMark]?
    var needingComparison: [String]?

    var leafNoteUID: String? = nil
    var leafUID: String? = nil
    var pageUID: String? = nil
    var leafBaseline: Data? = nil
    var leafReplacements: [String: [String]]? = nil
    var leafCanvasSnapshot: LeafCanvasSnapshot? = nil
    var legacyOnly: Bool? = nil

    init?(_ checkpoint: DrawingCheckpoint) {
        guard checkpoint.questions != nil || checkpoint.questionsBaseline != nil || checkpoint.questionsNeedingComparison != nil || checkpoint.leafUID != nil || checkpoint.legacyOnly == true else { return nil }
        leafNoteUID = checkpoint.leafNoteUID
        leafUID = checkpoint.leafUID; pageUID = checkpoint.pageUID
        leafBaseline = checkpoint.leafBaseline; leafReplacements = checkpoint.leafReplacements
        leafCanvasSnapshot = checkpoint.leafCanvasSnapshot; legacyOnly = checkpoint.legacyOnly
        questions = checkpoint.questions
        baseline = checkpoint.questionsBaseline
        needingComparison = checkpoint.questionsNeedingComparison?.sorted()
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

/// A drawing being written, kept beside the study while the box is open, so a crash, a quit or
/// iPadOS closing the app in the background doesn't lose it. Typed words already survived
/// (AppModel.keepUnsaved), but the ink lived only in the canvas until Insert (2026-10-06). One file
/// per window (its unsaved-note slot, StudyWindows) in the store's own folder, so a debug copy on a
/// scratch store never picks up the real app's drawing; written whole each time (atomically), and
/// removed when the box closes.
struct DrawingCheckpoint: Codable, Equatable {
    /// The note the drawing goes into, as the editor had it.
    var editing: AppModel.Editing
    /// The drawing in the note being changed, if it's an edit.
    var replacing: String?
    var drawing: DrawingData
    var savedAt: Date
    /// The page's questions (Questions.swift), as the box had them; absent in copies made before them.
    var questions: [QuestionMark]?
    /// The words originally observed, never reconstructed from newer saved flags on recovery.
    var questionsBaseline: [QuestionMark]? = nil
    /// Older checkpoints have no baseline; explicit comparison must survive another checkpoint.
    var questionsNeedingComparison: [String]? = nil

    var leafNoteUID: String? = nil
    var leafUID: String? = nil
    var pageUID: String? = nil
    var leafBaseline: Data? = nil
    var leafReplacements: [String: [String]]? = nil
    var leafCanvasSnapshot: LeafCanvasSnapshot? = nil
    var legacyOnly: Bool? = nil

    static let fileName = "DrawingInProgress.json"

    /// The first window's file, then "DrawingInProgress#1.json" and so on for the others.
    static func url(in folder: URL, slot: Int = 0) -> URL {
        folder.appending(path: slot == 0 ? fileName : "DrawingInProgress#\(slot).json")
    }

    func write(in folder: URL, slot: Int = 0) throws {
        try Self.write(try encoded(), in: folder, slot: slot)
    }

    /// The file's bytes, made off the main thread while the Pencil writes (DrawingSheet).
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    private static let slotLock = NSLock()
    private nonisolated(unsafe) static var slotGenerations: [String: Int] = [:]

    private static func slotKey(in folder: URL, slot: Int) -> String {
        url(in: folder, slot: slot).standardizedFileURL.path
    }

    /// Reserves the latest per-slot generation for an asynchronous checkpoint write/clear.
    /// Any synchronous `write`/`clear` (or newer reservation) bumps this generation and invalidates older workers.
    static func beginSlotGeneration(in folder: URL, slot: Int = 0) -> Int {
        let key = slotKey(in: folder, slot: slot)
        return slotLock.withLock {
            let next = (slotGenerations[key] ?? 0) + 1
            slotGenerations[key] = next
            return next
        }
    }

    /// Written whole (atomically): a write that fails leaves the last good copy as it was.
    /// When `expectedGeneration` is provided (detached async writer), commits only if no newer write or
    /// clear has superseded that generation; returns `false` if superseded.
    @discardableResult
    static func write(_ data: Data, in folder: URL, slot: Int = 0, expectedGeneration: Int? = nil) throws -> Bool {
        let key = slotKey(in: folder, slot: slot)
        let committed: Bool = try slotLock.withLock {
            if let expectedGeneration {
                guard slotGenerations[key] == expectedGeneration else { return false }
            } else {
                slotGenerations[key] = (slotGenerations[key] ?? 0) + 1
            }
            try data.write(to: url(in: folder, slot: slot), options: .atomic)
            return true
        }
        if committed { tell(slot, data, folder: folder) }
        return committed
    }

    /// Each window's model, told of its slot's recovery copy in the study's folder (written, or let
    /// go: nil), so its unfinished work is kept in the synced study on its own clock
    /// (UnfinishedWork.swift). The recovery copy stays this device's backstop either way.
    @MainActor static var observers: [Int: (Data?) -> Void] = [:]

    @MainActor static func notifyChanged(in folder: URL, slot: Int = 0, data: Data?, expectedGeneration: Int? = nil) {
        guard folder.standardizedFileURL.path == Store.folder.standardizedFileURL.path else { return }
        if let expectedGeneration {
            let key = slotKey(in: folder, slot: slot)
            let isCurrent = slotLock.withLock { slotGenerations[key] == expectedGeneration }
            guard isCurrent else { return }
        }
        observers[slot]?(data)
    }

    private static func tell(_ slot: Int, _ data: Data?, folder: URL) {
        guard Thread.isMainThread, folder.standardizedFileURL.path == Store.folder.standardizedFileURL.path else { return }
        MainActor.assumeIsolated { observers[slot]?(data) }
    }

    static func read(in folder: URL, slot: Int = 0) -> DrawingCheckpoint? {
        guard let data = try? Data(contentsOf: url(in: folder, slot: slot)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DrawingCheckpoint.self, from: data)
    }

    /// The new note this copy's ink goes into was saved (AppModel.noteSavedForDrawing): the copy
    /// takes the note as it is now, so a launch after a crash reopens the ink in it.
    static func noteSaved(_ editing: AppModel.Editing, was unsaved: String, in folder: URL, slot: Int = 0) {
        guard var copy = read(in: folder, slot: slot), copy.editing.noteUID == nil, copy.editing.id == unsaved else { return }
        copy.editing = editing
        try? copy.write(in: folder, slot: slot)
    }

    @discardableResult
    static func clear(in folder: URL, slot: Int = 0, expectedGeneration: Int? = nil) -> Bool {
        let key = slotKey(in: folder, slot: slot)
        let committed: Bool = slotLock.withLock {
            if let expectedGeneration {
                guard slotGenerations[key] == expectedGeneration else { return false }
            } else {
                slotGenerations[key] = (slotGenerations[key] ?? 0) + 1
            }
            try? FileManager.default.removeItem(at: url(in: folder, slot: slot))
            return true
        }
        if committed { tell(slot, nil, folder: folder) }
        return committed
    }

    /// A checkpoint that can't go back into its note (another note is open): kept under a dated
    /// name in the same folder rather than lost or reopened in the wrong note.
    @discardableResult
    static func setAside(in folder: URL, slot: Int = 0, now: Date = .now) -> URL? {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        let kept = folder.appending(path: "DrawingInProgress-\(stamp)\(slot == 0 ? "" : "-\(slot)").json")
        do {
            try FileManager.default.moveItem(at: url(in: folder, slot: slot), to: kept)
            return kept
        } catch {
            return nil
        }
    }
}

extension AppModel {
    /// Only this window's matching request can acknowledge its recovered ink.
    func finishDrawingRecovery(_ request: DrawingRequest) {
        guard drawing?.id == request.id else { return }
        request.recovery?.finish(request: request.id, slot: slot)
    }

    /// A disappearing view cannot delete a recovery that has not reached the study or been
    /// explicitly discarded, or the checkpoint of a different request/window.
    func clearClosedDrawingCheckpoint(_ request: DrawingRequest, folder: URL = Store.folder) {
        guard drawing == nil, !request.hasUnsavedRecovery,
              request.recovery?.belongs(to: request.id, slot: slot) ?? true else { return }
        DrawingCheckpoint.clear(in: folder, slot: slot)
    }

    /// At launch (and as another window opens), after `recoverUnsavedNote`: reopens a drawing that was
    /// being written in this window's slot when the app last stopped, in its note, with the box open
    /// as it was. The note is opened afresh if its words were saved (or a new note on the same
    /// words, as for unsaved words, if it's gone).
    func recoverDrawing(folder: URL = Store.folder) {
        guard drawing == nil, let checkpoint = DrawingCheckpoint.read(in: folder, slot: slot) else { return }
        var belongs = editing?.id == checkpoint.editing.id
        if editing == nil {
            if let uid = checkpoint.editing.noteUID, let note = actions.note(uid) {
                open(note)
            } else {
                var e = checkpoint.editing
                e.noteUID = nil
                e.baseUID = nil
                e.otherHeads = []
                e.original = ""
                editing = e
                column = .detail
            }
            belongs = editing != nil
        }
        guard belongs else {
            let kept = DrawingCheckpoint.setAside(in: folder, slot: slot)
            message = Self.keptPageMessage(kept)
            return
        }
        var request = recoveredRequest(checkpoint)
        request.sermonUID = sermonFor(leafUID: checkpoint.leafUID, editing: editing)
        if request.sermonUID != nil { request.leafEditingContext = editing }
        // One host a request (lane leaf-tabs): its sermon's tab, else its leaf's, else the sheet or the pane.
        request.leafTab = leafTabHost(for: request)
        // A leaf never has two live boxes: one being written in another window keeps it, and this copy is set aside.
        if let uid = request.leafUID, let other = BoxTabState.writer(of: uid), other !== self {
            let kept = DrawingCheckpoint.setAside(in: folder, slot: slot)
            message = Self.keptPageMessage(kept)
            return
        }
        message = Self.reopenedPageMessage
        // No drawing box before the first frame (LaunchBox.swift): during the launch's hold the same request waits,
        // decided and kept, and the hold's end shows it.
        if launchHeld {
            keepRecoveredForLaunch(request, folder: folder)
            return
        }
        drawing = request
        bringBoxTabForward(request)
    }

    /// The request a recovery copy reopens: its page, marks and leaf history as the copy kept them, its
    /// recovery not yet acknowledged.
    func recoveredRequest(_ checkpoint: DrawingCheckpoint) -> DrawingRequest {
        var request = DrawingRequest(replacing: checkpoint.replacing, initial: checkpoint.drawing, questions: checkpoint.questions,
                                     questionsBaseline: checkpoint.questionsBaseline, questionsNeedingComparison: checkpoint.questionsNeedingComparison,
                                     leafUID: checkpoint.leafUID, pageUID: checkpoint.pageUID, leafBaseline: WritingElement.decode(checkpoint.leafBaseline ?? Data()), leafReplacements: checkpoint.leafReplacements ?? [:], leafNoteUID: checkpoint.leafNoteUID, leafCanvasSnapshot: checkpoint.leafCanvasSnapshot, legacyOnly: checkpoint.legacyOnly ?? false)
        request.recovery = DrawingRecoveryState(request: request.id, slot: slot)
        return request
    }

    static let reopenedPageMessage = "Reopened a handwritten page you hadn’t finished"
    /// A recovered page that couldn't go back into its note, set aside in a file of its own.
    static func keptPageMessage(_ kept: URL?) -> String {
        "A handwritten page you hadn’t finished is kept in \(kept?.lastPathComponent ?? DrawingCheckpoint.fileName)"
    }
}
