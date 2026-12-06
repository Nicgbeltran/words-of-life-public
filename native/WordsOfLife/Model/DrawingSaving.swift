import Foundation

/// "Did that save?" in the drawing box (the newcomer walkthrough's ideas 12, 13, 14 and 68, written
/// for a sermon on the iPad). Two places hold ink, and the box says which, in words that don't
/// promise more than is true:
/// - **the recovery copy** (DrawingCheckpoint): a file beside the store on this device, written as
///   the ink is written, so a crash or iPadOS closing the app reopens the drawing. It isn't the
///   study, and nothing syncs it.
/// - **the study**: Save (keep writing) and Save and close put the drawing into the note and save
///   the note, as Insert did. That's on this device; iCloud sync takes the study to the others,
///   which the box doesn't check (sync status is the sidebar's).
struct DrawingSaveState: Equatable {
    /// When Save last put this drawing into the study (nil before the first Save in this box).
    var savedAt: Date?
    /// What the page shows is what's in the study, as of the last check (an opened drawing starts so).
    var inStudy = false
    /// When the recovery copy of what the page shows was last written.
    var recoveryAt: Date?
    /// The last recovery copy or Save that failed, until one works.
    var problem: Problem?
    /// Why Save can't put the drawing into the study by itself: the note waits for its own decision.
    var waits: Wait?

    enum Wait: Equatable {
        /// A draft from Claude being edited: saving it accepts it.
        case draft
        /// A note edited on two devices: saving it chooses between the versions.
        case versions
    }

    struct Problem: Equatable {
        var short: String
        var detail: String

        static func recovery(_ error: Error, device: String) -> Problem {
            Problem(short: "No recovery copy",
                    detail: "Couldn’t keep a recovery copy on this \(device): \(error.localizedDescription). The last copy is kept, "
                        + "and it’s tried again in a few seconds.")
        }

        static func save(_ reason: String?) -> Problem {
            Problem(short: "Not saved", detail: "Couldn’t save the drawing in your study" + (reason.map { ": \($0)" } ?? "") + ".")
        }
    }

    enum Tone: Equatable { case quiet, good, waiting, bad }

    struct Summary: Equatable {
        var symbol: String
        /// A few words, for beside the note's verse.
        var short: String
        /// The whole of it, for the popover and VoiceOver.
        var detail: String
        var tone: Tone
    }

    /// What to show. `writing`: the page changed since the last check; `empty`: nothing is on the
    /// page. Nil when there's nothing to say (a new page with nothing written).
    func summary(writing: Bool, empty: Bool, device: String, time: (Date) -> String = Self.clock) -> Summary? {
        let wait = switch waits {
        case .draft?: " This note is a draft from Claude: Save and close puts the drawing in it, then Accept the draft to keep it."
        case .versions?: " This note has two versions to choose between: Save and close puts the drawing in it, then Save the note to keep it."
        case nil: ""
        }
        if let problem {
            return Summary(symbol: "exclamationmark.triangle.fill", short: problem.short, detail: problem.detail + wait, tone: .bad)
        }
        if inStudy, !writing {
            let when = savedAt.map { " at \(time($0))" } ?? ""
            return Summary(symbol: "checkmark.circle.fill", short: savedAt.map { "Saved \(time($0))" } ?? "Saved",
                           detail: "Saved in your study on this \(device)\(when). iCloud sync takes the study to your other devices; "
                               + "this doesn’t check that it has.", tone: .good)
        }
        let lastSaved = savedAt.map { " Last saved in the study at \(time($0))." } ?? ""
        if let recoveryAt {
            return Summary(symbol: "lifepreserver", short: "Recovery copy \(time(recoveryAt))",
                           detail: "A recovery copy is kept on this \(device) (last at \(time(recoveryAt))): if the app stops, it reopens this "
                               + "drawing. It isn’t in your study yet; Save puts it there.\(lastSaved)\(wait)",
                           tone: .waiting)
        }
        if empty, savedAt == nil, !inStudy { return nil }
        return Summary(symbol: "circle.dashed", short: "Not saved yet",
                       detail: "Not saved yet: a recovery copy is made a moment after you write, and Save puts the drawing in your study.\(lastSaved)\(wait)",
                       tone: .quiet)
    }

    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

/// When the recovery copy is written (idea 14): a moment after the writing pauses, as before, but
/// never more than `most` seconds after the first change it doesn't hold, so steady writing through
/// a sermon (a stroke every half second, no pause of a second) is still copied. A copy that failed
/// is tried again after `retry` seconds rather than at every stroke, keeping the last good file
/// (DrawingCheckpoint writes atomically).
/// Lane w1-ink: when a page's save by itself may start.
enum DrawingSaving {
    /// A stroke held down longer than this doesn't hold the save back any longer (a stuck touch, a Pencil resting on
    /// the glass): the save goes ahead, as it always did, and the recovery copy keeps what's written meanwhile.
    static let leafSaveWaitMost: TimeInterval = 10

    /// Whether the leaf's save waits a moment more: while a lasso move is under way (its strokes are off the canvas),
    /// while the page is moving ("it freezes before it lets me move", 2026-11-04), and while a stroke is under way
    /// (a save in the middle of a stroke held that stroke's own ink back), but never past `leafSaveWaitMost` for the
    /// stroke, so a stuck "down" can't hold a save forever.
    static func leafSaveWaits(lassoMoving: Bool, pageMoving: Bool, strokeUnderWay: Bool, waited: TimeInterval) -> Bool {
        if lassoMoving || pageMoving { return true }
        return strokeUnderWay && waited < leafSaveWaitMost
    }
}

struct CheckpointClock: Equatable {
    static let quiet: TimeInterval = 1
    static let most: TimeInterval = 10
    static let retry: TimeInterval = 5

    /// The first change not yet in a copy, and the latest.
    private(set) var pendingSince: Date?
    private(set) var lastChange: Date?
    private(set) var failedAt: Date?

    mutating func changed(at now: Date) {
        if pendingSince == nil { pendingSince = now }
        lastChange = now
    }

    /// How long to wait before writing, or nil with nothing to write: a second after the latest
    /// change, but no later than ten seconds after the first one waiting, and not within five
    /// seconds of a copy that failed.
    func delay(now: Date) -> TimeInterval? {
        guard let pendingSince else { return nil }
        var due = min((lastChange ?? now).addingTimeInterval(Self.quiet), pendingSince.addingTimeInterval(Self.most))
        if let failedAt { due = max(due, failedAt.addingTimeInterval(Self.retry)) }
        return max(0, due.timeIntervalSince(now))
    }

    /// A copy of the page as it was at `startedAt` was written (or none was needed): changes made
    /// while it was being made are still waiting, counted from then.
    mutating func wrote(startedAt: Date) {
        failedAt = nil
        if let lastChange, lastChange > startedAt {
            pendingSince = startedAt
        } else {
            pendingSince = nil
        }
    }

    mutating func failed(at now: Date) {
        failedAt = now
    }
}

/// When the drawing box saves the page into its note by itself (lane S2 step 2; the author, 2026-10-23:
/// "auto-save sermons/all notes so then I just close it when I want"): two minutes after writing
/// pauses, at most ten minutes into steady writing, and never within ten minutes of the last save,
/// so a sermon makes about six revisions an hour, not one per stroke (each is a whole page, kept and
/// synced). Done and the app leaving for the background save at once, outside this clock; the
/// recovery copy (CheckpointClock) keeps what's written in between. After a save that failed it
/// waits, until one made by hand (⌘S, Done) works.
struct AutosaveClock: Equatable {
    static let quiet: TimeInterval = 120
    static let most: TimeInterval = 600
    static let floor: TimeInterval = 600

    /// The first change not yet saved, the latest, the last save, and whether a failure paused it.
    private(set) var pendingSince: Date?
    private(set) var lastChange: Date?
    private(set) var lastSave: Date?
    private(set) var paused = false

    mutating func changed(at now: Date) {
        if pendingSince == nil { pendingSince = now }
        lastChange = now
    }

    /// How long to wait before saving, or nil with nothing to save or while paused.
    func delay(now: Date) -> TimeInterval? {
        guard !paused, let pendingSince else { return nil }
        var due = min((lastChange ?? now).addingTimeInterval(Self.quiet), pendingSince.addingTimeInterval(Self.most))
        if let lastSave { due = max(due, lastSave.addingTimeInterval(Self.floor)) }
        return max(0, due.timeIntervalSince(now))
    }

    /// The page as it was at `startedAt` is in the study (saved now, by hand or by itself): changes
    /// made since are still waiting, counted from then, and a pause after a failure ends.
    mutating func saved(startedAt: Date) {
        lastSave = startedAt
        paused = false
        if let lastChange, lastChange > startedAt { pendingSince = startedAt } else { pendingSince = nil }
    }

    /// Nothing needed saving (the page is what's in the study).
    mutating func nothingToSave() { pendingSince = nil }

    /// A save failed: no more by itself until one by hand works (`saved`).
    mutating func failed() { paused = true }
}

/// The drawing box's typed editing session outlives the keyboard: a stroke puts it away before
/// an automatic ink save runs. Folding the words ends that session; an explicit Save uses focus.
struct DrawingTypedWords {
    private(set) var changedHere = false
    private var continuing = false

    mutating func changed() { changedHere = true; continuing = true }
    mutating func saved() { changedHere = false }
    mutating func folded() { continuing = false }

    func keepingTyped(focused: Bool, automatically: Bool) -> Bool {
        focused || (automatically && continuing)
    }
}
