import Foundation
import Observation
import SwiftData

/// A checked backup status, independent of CloudKit delivery. Never creates a marker before
/// Backups' atomic write has finished. Rechecking an open app also retries a failed day.
@MainActor @Observable
final class LifecycleBackups {
    private(set) var lastSuccessful: Date?
    private(set) var problem: String?
    private(set) var running = false
    private var lastCheck: Date?
    private var day: String?
    /// When today's copy was first found due: how long it has waited (`mayStart`).
    private var dueSince: Date?
    /// Whether this copy has looked yet (before that Ready for Sunday says Checking…, never "none").
    var checked: Bool { lastCheck != nil }

    static func key(_ date: Date, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Whether a due copy may start now. Its snapshot holds the main actor for 1.4–2 s (more on the
    /// real iPad), so while the app is in use it waits for a pause in touching it, longer while he's
    /// writing, and never past `patience`. Leaving the app takes it at once (`takeDueBackup`).
    static let quiet: TimeInterval = 20
    static let writingPatience: TimeInterval = 30 * 60
    static let patience: TimeInterval = 2 * 60 * 60
    /// With no copy this recent, one doesn't wait at all. This one survives a relaunch, as how long
    /// today's has waited doesn't: a build that keeps dying within seconds still gets its copy.
    static let overdue: TimeInterval = 36 * 60 * 60
    static func mayStart(idle: TimeInterval, waited: TimeInterval, writing: Bool) -> Bool {
        if waited >= patience { return true }
        guard idle >= quiet else { return false }
        return !writing || waited >= writingPatience
    }

    /// `takes`: given how long it has waited, whether a copy that's due may start now.
    func check(_ context: ModelContext, now: Date = .now, folder: URL = Backups.folder, force: Bool = false,
               takes: (TimeInterval) -> Bool = { _ in true }) {
        guard !running else { return }
        let key = Self.key(now)
        guard force || day != key || lastCheck.map({ now.timeIntervalSince($0) >= 55 }) != false else { return }
        day = key; lastCheck = now
        let target = folder.appending(path: "study-\(key).json")
        refresh(folder)
        guard !FileManager.default.fileExists(atPath: target.path) else { problem = nil; dueSince = nil; return }
        let since = dueSince ?? now
        dueSince = since
        let isOverdue = lastSuccessful.map { now.timeIntervalSince($0) >= Self.overdue } ?? true
        guard isOverdue || takes(now.timeIntervalSince(since)) else { return }
        guard let task = Backups.scheduleIfDue(context, now: now, folder: folder) else { return }
        running = true
        Task { [weak self] in
            await task.value
            guard let self else { return }
            self.running = false
            if FileManager.default.fileExists(atPath: target.path) {
                self.dueSince = nil
                self.problem = nil; self.refresh(folder)
            } else {
                self.problem = "Today’s backup could not be written. Earlier copies are kept; it will retry while the app is open."
            }
        }
    }

    private func refresh(_ folder: URL) {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        lastSuccessful = urls.filter { $0.lastPathComponent.hasPrefix("study-") && $0.pathExtension == "json" }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }
}

enum PrayerInvalidation {
    /// The prayer records, and the flags on ink. A note's save counts only when its words hold a
    /// typed prayer line, before or after (`notesTouchPrayer`): every note's save counted before, so
    /// each typed note's autosave read every prayer and question twice on the main actor (lane
    /// speed-audit). A drawing's save changes no prayer: ink prayers are flags.
    static let entities: Set<String> = ["PrayerDetails", "PrayerRevision", "PrayerSettings", "PrayerHand", "PrayerEvent",
                                       "PrayerUpdate", "QuestionFlag"]
    static func affectsPrayer(_ names: Set<String>?) -> Bool {
        guard let names else { return true } // missing metadata: correctness before cache reuse
        let unqualified = Set(names.map { $0.split(separator: ".").last.map(String.init) ?? $0 })
        return !entities.isDisjoint(with: unqualified) || unqualified.contains { $0.hasPrefix("Prayer") }
    }

    /// Whether a line is a typed prayer or its answer, as `Questions.typedLine` reads them.
    static func holdsPrayer(_ body: String) -> Bool {
        body.split(separator: "\n", omittingEmptySubsequences: false).contains { Daily.prayer(inLine: $0) != nil }
    }

    /// What a save's notes held, taken before the save (`willSave`): each new revision's words and
    /// its parent's uid, and each changed note's uid.
    struct PendingNotes {
        /// A new revision's words, and the revisions it replaces (its parent and the heads it merged).
        var revisions: [(body: String, replaces: [String])] = []
        var notes: [String] = []
        static func of(_ models: [any PersistentModel]) -> PendingNotes {
            var pending = PendingNotes()
            for model in models {
                if let revision = model as? NoteRevision { pending.revisions.append((revision.body, [revision.parentUID].compactMap { $0 } + revision.mergedUIDs)) }
                else if let note = model as? Note { pending.notes.append(note.uid) }
            }
            return pending
        }
    }

    /// Whether the notes a save touched can change the prayers: a revision whose words, or the words
    /// of any revision it replaces, hold a prayer line; a revision whose drawings (which carry ink
    /// prayer flags) differ from those it replaces; or a note (trashed, restored, refiled) whose current
    /// words do.
    @MainActor static func notesTouchPrayer(_ pending: PendingNotes, actions: StudyActions) -> Bool {
        for revision in pending.revisions {
            if holdsPrayer(revision.body) { return true }
            let drawings = Set(DrawingFormat.references(in: revision.body))
            for replaced in revision.replaces {
                guard let before = actions.fetch(NoteRevision.self, #Predicate { $0.uid == replaced }).first else { continue }
                if holdsPrayer(before.body) || Set(DrawingFormat.references(in: before.body)) != drawings { return true }
            }
        }
        for uid in pending.notes {
            if let note = actions.note(uid), holdsPrayer(actions.body(note)) { return true }
        }
        return false
    }

    static func entities(in note: Notification) -> Set<String>? {
        var names = Set<String>(), known = false
        for key in [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers] {
            let value = note.userInfo?[key] ?? note.userInfo?[key.rawValue]
            if let ids = value as? [PersistentIdentifier] { names.formUnion(ids.map(\.entityName)); known = true }
            if let ids = value as? Set<PersistentIdentifier> { names.formUnion(ids.map(\.entityName)); known = true }
        }
        return known ? names : nil
    }
}

enum TodayAnchor: String, CaseIterable { case read, pray, review }

@MainActor @Observable
final class TodaySummaryCache {
    struct Snapshot {
        var day = ""
        var reads: [String: Set<String>] = [:]
        var plans: [ReadingPlan] = []
        /// Each plan's days skipped on purpose (lane Plan reading days), worked out with the rest.
        var skips: [String: Set<String>] = [:]
        var waiting = 0
        var heading: TodayHeading?
        var queues: [Int: (cards: [StudyActions.ReviewCard], waiting: Int, reviewedToday: Int)] = [:]
        var anniversaries: [(card: StudyActions.ReviewCard, yearsAgo: Int)] = []
    }
    private(set) var snapshot = Snapshot()
    private var revision: Int?
    private var reviewStamp: String?
    private var cachedReviewItems: [StudyActions.ReviewCard] = []
    private var cachedBaseQueue: (cards: [StudyActions.ReviewCard], waiting: Int, reviewedToday: Int)?
    private var cachedAnniversaries: [(card: StudyActions.ReviewCard, yearsAgo: Int)] = []

    func needsLoad(revision: Int, day: String, more: Int) -> Bool {
        self.revision != revision || snapshot.day != day || snapshot.queues[more] == nil
    }
    func load(_ actions: StudyActions, revision: Int, day: String, memoryDue: Int, more: Int = 0, reviewKey: String? = nil) {
        if self.revision == revision, snapshot.day == day, snapshot.queues[more] != nil { return }
        if self.revision != revision || snapshot.day != day {
            let reads = actions.readDays()
            let plans = actions.fetch(ReadingPlan.self).sorted { $0.createdAt > $1.createdAt }
            let rKey = reviewKey.map { "\($0)|\(day)" }
            let queue: (cards: [StudyActions.ReviewCard], waiting: Int, reviewedToday: Int)
            let anniversaries: [(card: StudyActions.ReviewCard, yearsAgo: Int)]
            if let rKey, reviewStamp == rKey, let keptQueue = cachedBaseQueue {
                queue = keptQueue
                anniversaries = cachedAnniversaries
            } else {
                // The review cards once, for the queue and the anniversaries (lane speed-audit).
                let items = actions.reviewItems()
                queue = actions.reviewQueue(today: day, items: items)
                anniversaries = actions.onThisDay(today: day, items: items)
                cachedReviewItems = items
                cachedBaseQueue = queue
                cachedAnniversaries = anniversaries
                reviewStamp = rKey
            }
            let first = plans.first { $0.removedAt == nil && $0.finishedAt == nil }
            snapshot = Snapshot(day: day, reads: reads, plans: plans, skips: PlanSkips.skipped(actions.fetch(ReadingPlanSkip.self)),
                                waiting: queue.cards.count + memoryDue, heading: TodayHeading.make(today: day, daysRead: Daily.daysRead(Set(reads.values.flatMap { $0 }), month: String(day.prefix(7))) /* lane w1-frontdoor */,
                                                           plan: first.map { (name: $0.name, startOn: $0.startOn) }, waiting: queue.cards.count + memoryDue),
                                queues: [0: queue], anniversaries: anniversaries)
            self.revision = revision
        }
        if snapshot.queues[more] == nil {
            snapshot.queues[more] = cachedReviewItems.isEmpty
                ? actions.reviewQueue(today: day, more: more)
                : actions.reviewQueue(today: day, more: more, items: cachedReviewItems)
        }
    }
}

extension AppModel {
    func watchLocalSaves() {
        guard localSaveObserver == nil else { return }
        pulse.watchesLocalSaves = true
        localWillSaveObserver = NotificationCenter.default.addObserver(forName: ModelContext.willSave, object: context, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let models = self.context.insertedModelsArray + self.context.changedModelsArray + self.context.deletedModelsArray
                self.localPendingEntities = Set(models.map { $0.persistentModelID.entityName })
                self.localPendingNotes = PrayerInvalidation.PendingNotes.of(models)
                self.localPendingAvailabilityChange = models.isEmpty ? nil : self.pulse.prayerAvailability.affects(models)
            }
        }
        localSaveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pendingNotes = self.localPendingNotes
                let affectsPrayer = PrayerInvalidation.affectsPrayer(PrayerInvalidation.entities(in: note) ?? self.localPendingEntities)
                    || (pendingNotes.map { PrayerInvalidation.notesTouchPrayer($0, actions: self.actions) } ?? true)
                let affectsAvailability = self.localPendingAvailabilityChange ?? PrayerInvalidation.affectsPrayer(PrayerInvalidation.entities(in: note))
                if affectsPrayer { self.pulse.prayerRevision += 1 }
                if affectsAvailability { self.pulse.prayerAvailabilityRevision += 1 }
                self.localPendingEntities = nil
                self.localPendingNotes = nil
                self.localPendingAvailabilityChange = nil
                self.pulse.ledger.localSaveFailure = nil
                self.changedForSync()
                if self.keepsArchive { self.pulse.ledger.writeAsync(in: Store.folder) }
                // Defer until after the save notification, outside any rendering or in-progress
                // StudyActions transaction, and only for a save prayer reads: these read every prayer
                // and question on the main actor, which every save on the iPad waited for. A burst
                // of saves reads once, after it.
                if self.keepsArchive, affectsPrayer || affectsAvailability {
                    self.prayerSurfaceAfterSave?.cancel()
                    self.prayerSurfaceAfterSave = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(800))
                        guard let self, !Task.isCancelled else { return }
                        self.loadPrayerSurfacePresentation(at: self.prayerClockDate(.now))
                        await self.loadPrayerAvailability()
                    }
                }
            }
        }
    }

    func lifecycleMaintenance(at date: Date = .now, force: Bool = false) {
        // The move of handwriting into leaves, if no window's task has started it by now.
        endLeafDeferralIfDue(at: date)
        let day = LifecycleBackups.key(date)
        if pulse.localDay != day { pulse.localDay = day; pulse.dayRevision += 1 }
        // The launch's one pass comes after its first frame (LaunchHold.swift).
        guard !launchHeld else { return }
        let phase = LaunchPhases.begin(.upkeep)
        defer { LaunchPhases.end(phase) }
        loadTodaySummary()
        // The Today widget follows a reading marked read, a chapter turned and midnight (decision 176);
        // unchanged, nothing is written.
        publishTodayWidget(at: date)
        loadPrayerSurfacePresentation(at: prayerClockDate(date))
        Task { await loadPrayerAvailability(at: date) }
        reconcilePrayerSession()
        Task { await refreshPrayerFocus() }
        if keepsArchive { pulse.backupStatus.check(context, now: date, force: force, takes: backupMayStart) }
        if showingPrayer || showingToday { loadPrayerPresentation(at: prayerClockDate(date)) }
    }

    private static let todayReviewEntities = ["Note", "NoteRevision", "Mark", "ReviewState"]

    func loadTodaySummary(more: Int = 0) {
        guard !launchHeld else { return }
        guard pulse.todaySummary.needsLoad(revision: revision, day: today, more: more) else { return }
        let reviewKey = actions.context.hasChanges ? nil : stamp(of: Self.todayReviewEntities)
        pulse.todaySummary.load(actions, revision: revision, day: today, memoryDue: memoryDueCount, more: more, reviewKey: reviewKey)
    }

    func scrollToday(to anchor: TodayAnchor) { todayAnchor = anchor; todayScrollRequest += 1 }
    func showToday(anchor: TodayAnchor) { scrollToday(to: anchor); showToday(); loadTodaySummary() }

    var todayNotePrayerItems: [QuestionItem] {
        pulse.prayerPresentation.snapshot?.filtered(category: pulse.surfaces.focusCategory).notePrayers ?? []
    }
}
