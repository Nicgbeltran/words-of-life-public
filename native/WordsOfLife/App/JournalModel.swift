import Foundation
import Observation
import SwiftData

// The journal's half of the app model (lane journal, docs/lanes/journal.md). The record and its rules
// are Model/JournalDays.swift: a journal day is a sermon record whose uid names a day, written in the
// sermon's box (Model/SermonBox.swift) and never a sermon anywhere else.
//
// - **Which day it is** is `journalToday`: the device's day of three hours ago (`JournalDays.today`), so
//   writing after midnight stays on tonight's page. What shows it follows `JournalState.revision`, which
//   a clock bumps when the day turns at 3 a.m. with the app open. The clock starts after the launch's
//   hold (LaunchHold.swift): nothing of the journal runs in the first frame's work.
// - **The lists read two small fetches** (`journalDays`, `journalFirstPassages`), kept until a sermon
//   record or a cited passage is next saved. Never a piece, a page or ink: a year of journal is tens of
//   thousands of pieces, and the Journal page and Today's line must not grow with it.
// - **Citing while a day's page is open goes to that day** (`citingSermon`), not to the sermon you're in.

/// A journal day as the Journal page lists it: plain values, made once per change.
struct JournalRow: Identifiable, Equatable, Sendable {
    /// The day, "2026-12-02".
    var day: String
    /// Its record's uid, "journal-2026-12-02".
    var uid: String
    /// "Wednesday, 2 December" (the year when it isn't this one).
    var heading: String
    /// The passage the day cited first, if any.
    var passage: String?
    var isToday: Bool
    var id: String { uid }
}

/// A window's journal state, kept beside its model (as `SermonSessionState` is), so AppModel holds no
/// new stored value.
@MainActor @Observable
final class JournalState {
    /// Moves when the journal's day turns (3 a.m.) and when a day is begun, taken to Trash or brought
    /// back (`journalChanged`): what shows the journal's day reads it, through `journalToday`.
    var revision = 0
    /// The journal day whose page is open in the box (its record's uid), for citing. Its own value, set
    /// only when it changes: the reader's cited marks read it, and must not follow every save of the box.
    var openUID: String?
    /// When a day in Trash was last asked for (Today's line, the calendar, Today's Journal): the Journal
    /// page opens its In Trash fold for it.
    var trashAskedAt: Date?
    /// The journal's day as the clock last saw it.
    @ObservationIgnored var day = JournalDays.today()
    @ObservationIgnored var clock: Task<Void, Never>?
    /// The lists, kept while no sermon record or cited passage has been saved since.
    @ObservationIgnored var rows: (stamp: String, rows: [JournalRow])?
    @ObservationIgnored var todayState: (stamp: String, written: Bool, passage: String?)?
    /// The model this state is for: an address can be used again by a later model (a test's, a closed
    /// window's), which must not be handed another's.
    @ObservationIgnored weak var owner: AppModel?

    private static var states: [ObjectIdentifier: JournalState] = [:]
    static func of(_ model: AppModel) -> JournalState {
        let id = ObjectIdentifier(model)
        if let found = states[id], found.owner === model { return found }
        states = states.filter { $0.value.owner != nil }
        let made = JournalState()
        made.owner = model
        states[id] = made
        return made
    }
}

extension AppModel {
    var journalState: JournalState { JournalState.of(self) }

    // MARK: Which day it is

    /// The journal's day now ("2026-12-02"): yesterday's until 3 a.m. Whatever shows it is drawn again
    /// when the day turns with the app open.
    var journalToday: String {
        let state = journalState
        _ = state.revision
        startJournalClock()
        return JournalDays.today()
    }

    /// Checks the journal's day against the clock: when it has turned, Today's line, the sidebar's row
    /// and the Journal page turn to the new day. True when it turned.
    @discardableResult
    func journalDayCheck(now: Date = .now) -> Bool {
        let state = journalState, day = JournalDays.today(now: now)
        guard state.day != day else { return false }
        state.day = day
        state.revision += 1
        return true
    }

    /// Wakes at the day's turn. After the launch's hold, never in the first frame's work; in stretches
    /// of a quarter of an hour at most, so a clock set forward or a time zone crossed is seen too. It
    /// holds the model only while it checks.
    private func startJournalClock() {
        let state = journalState
        guard state.clock == nil else { return }
        state.clock = Task { @MainActor [weak self] in
            await self?.afterLaunchHold()
            while !Task.isCancelled {
                let wait = max(1, JournalDays.nextTurn().timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(min(wait, 900)))
                guard let self, !Task.isCancelled else { return }
                self.journalDayCheck()
            }
        }
    }

    /// A journal day was begun, cited on, taken to Trash or brought back: what shows the journal is
    /// drawn again. The lists themselves are kept by what was saved (`journalStamp`), and a change made
    /// through the model's `save` or a page's first writing moves the study's revision too.
    func journalChanged() {
        journalState.revision += 1
    }

    // MARK: The day whose page is open

    /// `drawing` changed (its didSet): which journal day's page is open now, if one is.
    func journalBoxIs(_ request: DrawingRequest?) {
        let uid = request?.sermonUID.flatMap { JournalDays.isJournal($0) ? $0 : nil }
        let state = journalState
        if state.openUID != uid { state.openUID = uid }
    }

    /// The record Add reference only and the cited-verse marks act on: the journal day whose page is
    /// open in the box, else the sermon you're in. With a day's page open and Sunday's sermon still the
    /// one you're in, a passage is cited in the day.
    var citingSermon: SermonSession? {
        if let uid = journalState.openUID {
            _ = revision
            if let day = actions.sermon(uid), day.deletedAt == nil { return day }
        }
        return currentSermon
    }

    // MARK: Opening a day

    /// Opens a journal day's page in the drawing box (nil: today's). `day` is "2026-12-02", or the
    /// record's uid. The day's small record is made if it isn't here, the same on every device; nothing
    /// else of the day exists until he writes or cites on it. A day in the Trash doesn't open for
    /// writing, and while looking at the past nothing is made (as any change to the study).
    func openJournalDay(_ day: String? = nil) {
        TimingLog.action("journal.open")
        guard historyReturnToNow() else { return }
        // No record made for a box that couldn't open: a page recovered at launch comes first (LaunchBox.swift).
        if recoveredPageWaits() { return }
        let wanted = day.map { JournalDays.day(of: $0) ?? $0 } ?? journalToday
        guard SermonRecord.day(wanted) != nil else {
            problem = "“\(wanted)” isn't a day"
            return
        }
        do {
            let record = try actions.ensureJournalDay(wanted)
            // A day in Trash looks like an empty day on the calendar and from Today's line: say where it
            // is and show it there, with In Trash open, rather than only refusing.
            if record.deletedAt != nil {
                problem = JournalBox.inTrash
                journalState.trashAskedAt = .now
                openPlace(.journal)
                return
            }
            openSermonBox(record)
        } catch { report(error) }
    }

    // MARK: The lists

    /// What the journal's lists are kept by: a sermon record or a cited passage saved, here or arrived,
    /// and the day.
    private func journalStamp(_ today: String) -> String {
        stamp(of: ["SermonSession", "SermonPassage"]) + "|" + today
    }

    /// The days written on, the newest first, each with the passage it cited first. Two small reads
    /// (the days' records, their passages), kept until one of those is next saved; never pieces or ink.
    func journalRows() -> [JournalRow] {
        _ = revision
        let today = journalToday, state = journalState
        let stamp = journalStamp(today), clean = !actions.context.hasChanges
        if clean, let kept = state.rows, kept.stamp == stamp { return kept.rows }
        let rows = journalRows(of: actions.journalDays(), today: today)
        if clean { state.rows = (stamp, rows) }
        return rows
    }

    private func journalRows(of days: [SermonSession], today: String) -> [JournalRow] {
        guard !days.isEmpty else { return [] }
        let passages = actions.journalFirstPassages()
        return days.compactMap { record -> JournalRow? in
            guard let day = record.journalDay else { return nil }
            return JournalRow(day: day, uid: record.uid, heading: JournalDays.heading(day, today: today),
                              passage: passages[record.uid], isToday: day == today)
        }
    }

    /// The days written on, for the month grid's dots.
    func journalWrittenDays() -> Set<String> { Set(journalRows().map(\.day)) }

    /// Today's line on Today: whether today's day has anything on it, and the passage it cited first.
    /// One read of today's record by its uid and one of its passages, kept as the lists are.
    func journalTodayState() -> (written: Bool, passage: String?) {
        _ = revision
        let today = journalToday, state = journalState
        let stamp = journalStamp(today), clean = !actions.context.hasChanges
        if clean, let kept = state.todayState, kept.stamp == stamp { return (kept.written, kept.passage) }
        let found = actions.journalDayState(today)
        if clean { state.todayState = (stamp, found.written, found.passage) }
        return found
    }

    // MARK: Trash

    /// The journal days in the Trash, the newest first, for the Journal page's way back.
    func journalTrash() -> [JournalRow] {
        _ = revision
        let today = journalToday
        return journalRows(of: actions.journalDays(inTrash: true, written: false), today: today)
    }

    /// Moves a journal day to the Trash (`day`: "2026-12-02" or its record's uid). A tombstone: its page
    /// and passages stay with it and come back with Restore. Not while its page is open in the box.
    @discardableResult
    func trashJournalDay(_ day: String) -> Bool {
        guard historyReturnToNow() else { return false }
        let wanted = JournalDays.day(of: day) ?? day
        guard let record = actions.journalDay(wanted) else {
            problem = "That journal day isn't on this device yet"
            return false
        }
        guard record.deletedAt == nil else { return true }
        guard drawing?.sermonUID != record.uid else {
            problem = "Finish writing on this day's page first (Done), then move the day to Trash"
            return false
        }
        guard save({ try actions.trash(record) }) else { return false }
        journalChanged()
        message = "“\(record.displayTitle)” is in Trash, with its page; restore it from In Trash on the Journal page"
        return true
    }

    @discardableResult
    func trashJournalDay(_ row: JournalRow) -> Bool { trashJournalDay(row.day) }

    /// Brings a journal day back from the Trash.
    @discardableResult
    func restoreJournalDay(_ day: String) -> Bool {
        guard historyReturnToNow() else { return false }
        let wanted = JournalDays.day(of: day) ?? day
        guard let record = actions.journalDay(wanted) else {
            problem = "That journal day isn't on this device yet"
            return false
        }
        guard record.deletedAt != nil else { return true }
        guard save({ try actions.trash(record, restore: true) }) else { return false }
        journalChanged()
        message = "Restored “\(record.displayTitle)”"
        return true
    }

    @discardableResult
    func restoreJournalDay(_ row: JournalRow) -> Bool { restoreJournalDay(row.day) }
}
