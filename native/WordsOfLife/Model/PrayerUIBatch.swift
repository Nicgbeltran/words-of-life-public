import Foundation
import SwiftData

extension PrayerUI {
    struct BulkChange {
        var category: String?
        var priority: String?
        var dailyEnabled: Bool?
        var pinKind: String?
        var pinValue = ""
        var resting: Bool?
        func applying(to original: Prayers.Request) -> Prayers.Request {
            var value = original
            if let category { value.category = category }
            if let priority { value.priority = priority }
            if let dailyEnabled { value.dailyEnabled = dailyEnabled }
            if let pinKind { value.prayOnKind = pinKind; value.prayOnValue = pinKind == "none" ? "" : pinValue }
            return value
        }
    }
    /// Immutable, per-operation evidence. Later form choices never affect an earlier Undo.
    struct BulkUndo: Identifiable {
        var id = UUID()
        var prayerUID: String
        var before: Prayers.Request
        var after: Prayers.Request
        var previousResting: Bool
        var previousState: String
        var previousStateValue: PrayerSchema.State?
        var appliedResting: Bool?
        var flagUpdatedAt: Date
    }
}

extension StudyActions {
    /// Checked, bounded reads before mutation; duplicate resolution follows the shared rules.
    private func prayerUIBulkTarget(_ uid: String) throws -> (PrayerItem, [PrayerDetails]) {
        try requireHistoryNow()

        let flags = try context.fetch(FetchDescriptor<QuestionFlag>(predicate: #Predicate { $0.uid == uid }))
        let rows = try context.fetch(FetchDescriptor<PrayerDetails>(predicate: #Predicate { $0.uid == uid }))
        guard let flag = Questions.resolvedFlags(flags).first, flag.purposeKind == .prayer,
              let details = Prayers.details(rows)[uid] else {
            throw Problem.message("Open this source prayer and enroll it before bulk editing.")
        }
        var item = PrayerItem(flag: flag, details: details)
        if flag.kind == "typed" {
            // The shared adapter also carries legacy Answered: source-line state.
            _ = try context.fetch(FetchDescriptor<Note>())
            _ = try context.fetch(FetchDescriptor<NoteRevision>())
            guard let source = prayer(uid, includeRemoved: true) else { throw Problem.message("This source prayer is unavailable.") }
            item = source
        }
        guard !item.isRemoved else { throw Problem.message("Restore this request before changing it.") }
        return (item, rows)
    }

    /// A request's metadata and state save together. A batch still reports each request separately.
    func applyPrayerUIBulk(_ uid: String, original: Prayers.Request, change: PrayerUI.BulkChange,
                           at: Date = .now) throws -> PrayerUI.BulkUndo {
        try requireHistoryNow()

        return try prayerTransaction {
        let (current, rows) = try prayerUIBulkTarget(uid)
        guard let flag = current.flag else { throw Problem.message("This request is unavailable.") }
        let before = PrayerUI.request(current)
        var value = try PrayerUI.mergeMetadata(original: original, draft: change.applying(to: original), current: before)
        value.body = before.body
        value = try checkedPrayer(value)
        if change.resting != nil, current.isAnswered { throw Problem.message("Answered requests keep their state. Reopen one explicitly before pausing it.") }
        let wasResting = current.isResting
        let previousState = flag.prayerState
        let previousStateValue = try prayerState(uid)
        do {
            for row in rows { applyPrayer(value, to: row, at: at) }
            if flag.kind == "request" { flag.label = value.title }
            log("prayer-details", uid, flag.label)
            if let resting = change.resting, resting != wasResting {
                try appendPrayerState(flag, state: resting ? "resting" : "active")
                flag.prayerState = resting ? "resting" : "active"
                // Only a resting request can resume here, so prior answer writing/dates stay intact.
                log(resting ? "prayer-resting" : "prayer-reopened", uid, flag.label)
            }
            advanceFlag(flag, at: at)
            try savePrayerChanges()
            return .init(prayerUID: uid, before: before, after: value, previousResting: wasResting, previousState: previousState, previousStateValue: previousStateValue,
                         appliedResting: change.resting, flagUpdatedAt: flag.updatedAt)
        } catch { throw error }
        }
    }

    func undoPrayerUIBulk(_ token: PrayerUI.BulkUndo, at: Date = .now) throws {
        try requireHistoryNow()

        try prayerTransaction {
        let (current, rows) = try prayerUIBulkTarget(token.prayerUID)
        guard let flag = current.flag else { throw Problem.message("This request is unavailable.") }
        // All state and metadata checks happen before changing anything, including HistoryEvent.
        if let resting = token.appliedResting {
            guard !current.isAnswered, current.isResting == resting, flag.updatedAt == token.flagUpdatedAt else {
                throw Problem.message("The request changed after this bulk action. Review it before undoing.")
            }
        }
        var value = try PrayerUI.mergeMetadata(original: token.after, draft: token.before, current: PrayerUI.request(current))
        value.body = current.details?.body ?? value.body
        value = try checkedPrayer(value)
        do {
            for row in rows { applyPrayer(value, to: row, at: at) }
            if flag.kind == "request" { flag.label = value.title }
            if let applied = token.appliedResting, applied != token.previousResting {
                let state = token.previousStateValue
                try appendPrayerState(flag, state: state?.state ?? (token.previousState.isEmpty ? "active" : token.previousState),
                                      on: state?.on, explanation: state?.explanation ?? "",
                                      episodeUID: state?.answerEpisodeUID, resumeOn: state?.resumeOn)
                flag.prayerState = token.previousState
            }
            advanceFlag(flag, at: at)
            log("prayer-bulk-undone", token.prayerUID, flag.label)
            try savePrayerChanges()
        } catch { throw error }
        }
    }
}

extension PrayerUI {
    struct GroupPrayerUndo: Identifiable {
        var id = UUID()
        var day: String
        var requestUIDs: [String]
        var created: [StudyActions.PrayerUndoToken]
    }
}

extension StudyActions {
    /// One explicit group confirmation commits all new evidence together. Existing evidence,
    /// including imported and merged-source records, belongs to its original action, not Undo.
    func recordPrayerUIGroup(_ requestUIDs: [String], on day: String, confirmed: Bool) throws -> PrayerUI.GroupPrayerUndo {
        try requireHistoryNow()

        return try prayerTransaction {
            guard confirmed, !requestUIDs.isEmpty else { throw Problem.message("Confirm that you prayed for every selected request first.") }
            try Self.checkPrayerDay(day)
            try checkPrayerReads()
            let projection = try PrayerMergeProjection(self)
            let targets = try Array(Set(requestUIDs.map { try projection.canonical($0) })).sorted()
            for uid in targets {
                guard let item = prayer(uid), !item.isRemoved else { throw Problem.message("A selected request is unavailable. Review the selection before recording prayer.") }
            }
            let existing = try Set(resolvedPrayerEvents(on: day).filter(\.isLive).compactMap { event in
                try event.prayerUID.map { try projection.canonical($0) }
            })
            var created: [PrayerUndoToken] = []
            for uid in targets where !existing.contains(uid) {
                if let token = try prayedWithUndo(prayerUID: uid, on: day).1 { created.append(token) }
            }
            return .init(day: day, requestUIDs: targets, created: created)
        }
    }

    /// Conditional, atomic Undo only cancels records this group created. A changed record
    /// refuses the whole Undo, so another device's later correction cannot be overwritten.
    func undoPrayerUIGroup(_ token: PrayerUI.GroupPrayerUndo) throws {
        try requireHistoryNow()

        try prayerTransaction {
            let current = try resolvedPrayerEvents(on: token.day)
            for created in token.created {
                guard current.contains(created.event) else { throw Problem.message("A group prayer record changed. Review it before undoing.") }
            }
            for created in token.created { try undoPrayerTap(created) }
        }
    }
}
