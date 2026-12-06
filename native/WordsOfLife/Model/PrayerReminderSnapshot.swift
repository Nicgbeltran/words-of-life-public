import Foundation
import SwiftData

extension StudyActions {
    struct ReminderChoice: Identifiable, Equatable {
        var id: String
        var value: PrayerSchema.Reminder
    }
    func prayerReminderChoices() throws -> [ReminderChoice] {
        try prayerVersionHeads(PrayerReminderPolicy.self, targetUID: "prayer-reminders").map { row in
            try PrayerSchema.validate(PrayerReminderPolicy.self, row.payloadJSON)
            var value = try PrayerSchema.decode(PrayerSchema.Reminder.self, row.payloadJSON)
            if row.removedAt != nil { value.enabled = false }
            return ReminderChoice(id: row.uid, value: value)
        }
    }

    /// Read committed snapshots through a separate context at the lifecycle boundary. A read
    /// failure cancels local notifications; it must never be treated as an empty successful read.
    func prayerReminderInput(includeChoices: Bool = false) throws -> PrayerReminders.Input {
        let readKey = ObjectIdentifier(context)
        Self.prayerReadFailures.removeValue(forKey: readKey)
        defer { Self.prayerReadFailures.removeValue(forKey: readKey) }
        let choices = try prayerReminderChoices()
        guard choices.count <= 1 || includeChoices else { throw Problem.message("Compare the reminder settings saved on different devices before using reminders") }
        var input = PrayerReminders.Input()
        input.policy = choices.count <= 1 ? choices.first?.value ?? .init() : .init()
        if !input.policy.enabled && !includeChoices { return input }
        try checkPrayerReads()
        input.settings = Prayers.settings(try prayerRead(PrayerSettings.self))
        if input.settings.setupConfirmed && input.settings.firstDealConfirmed { try checkPrayerSetupReadiness(input.settings) }
        let items = prayers()
        let schedules = Dictionary(grouping: try prayerVersions(PrayerSchedule.self), by: \.targetUID)
        let states = Dictionary(grouping: try prayerVersions(PrayerStateChange.self), by: \.targetUID)
        for item in items {
            guard try canonicalPrayerUID(item.id) == item.id, !item.isRemoved, !item.isAnswered,
                  item.historyConflicts.isEmpty, let d = item.details, !d.isMonument,
                  d.rank.isFinite, d.scheduleConflicts.count <= 1,
                  !["situation-changed", "no-longer-current"].contains(item.historyState ?? item.flag?.prayerState ?? "") else { continue }
            let heads = try Self.prayerVersionHeads(states[item.id] ?? [])
            guard heads.count <= 1 else { continue }
            let state = try heads.first.map { try PrayerSchema.decode(PrayerSchema.State.self, $0.payloadJSON) }
            if item.isResting && state?.resumeOn == nil { continue }
            let scheduleHeads = try Self.prayerVersionHeads(schedules[item.id] ?? [])
            guard scheduleHeads.count <= 1 else { continue }
            let schedule = try scheduleHeads.first.map { row -> PrayerSchema.Schedule in
                if row.removedAt != nil { return .init() }
                try PrayerSchema.validate(PrayerSchedule.self, row.payloadJSON)
                return try PrayerSchema.decode(PrayerSchema.Schedule.self, row.payloadJSON)
            }
            let pin: PrayerDealer.Pin
            if d.prayOnKind == "date", PrayerDealer.date(d.prayOnValue) != nil { pin = .date(d.prayOnValue) }
            else if d.prayOnKind == "weekday", let index = Prayers.weekdays.firstIndex(of: d.prayOnValue.lowercased()) { pin = .weekday(index + 1) }
            else if d.prayOnKind == "none" { pin = .none }
            else { continue }
            let dates = PrayerScheduleResolution.importantDays(pin, schedule: schedule)
            input.requests.append(.init(candidate: .init(uid: item.id, dealKey: d.dealKey.isEmpty ? item.id : d.dealKey,
                                                        rank: d.rank, category: d.category, priority: Prayers.priorities.firstIndex(of: d.priority) ?? 1,
                                                        lastPrayedOn: nil, pin: pin,
                                                        person: PrayerDealer.personKey(subjectKind: d.subjectKind, personUID: d.personUID)), title: item.title, dailyEnabled: d.dailyEnabled,
                                        resumeOn: state?.resumeOn, schedule: schedule, importantDays: dates + [state?.resumeOn].compactMap { $0 }))
        }
        for versions in Dictionary(grouping: try prayerVersions(PrayerPersonCard.self), by: \.targetUID).values {
            let heads = try Self.prayerVersionHeads(versions)
            guard heads.count == 1, let row = heads.first, row.removedAt == nil else { continue }
            try PrayerSchema.validate(PrayerPersonCard.self, row.payloadJSON)
            let card = try PrayerSchema.decode(PrayerSchema.PersonCard.self, row.payloadJSON)
            if !card.removed {
                let uid = "person-card/" + card.personUID
                input.requests.append(.init(candidate: .init(uid: uid, dealKey: uid, rank: row.rank, category: card.category,
                                                            priority: Prayers.priorities.firstIndex(of: card.priority) ?? 1,
                                                            lastPrayedOn: nil, pin: .none, person: "person/" + card.personUID), title: card.name, dailyEnabled: card.dailyEnabled))
            }
        }
        for event in try resolvedPrayerEvents() where event.isLive {
            if let uid = event.prayerUID { input.prayed[event.on, default: []].insert(try canonicalPrayerUID(uid)) }
            if let uid = event.personUID { input.prayed[event.on, default: []].insert("person-card/" + uid) }
        }
        let physicalHands = Dictionary(grouping: try prayerRead(PrayerHand.self), by: \.uid)
        let liveHands = physicalHands.values.compactMap { copies -> PrayerHand? in
            let first = copies.sorted { a, b in
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                if (a.removedAt != nil) != (b.removedAt != nil) { return a.removedAt != nil }
                return (a.candidateUID, a.entriesJSON) < (b.candidateUID, b.entriesJSON)
            }.first
            return first?.removedAt == nil ? first : nil
        }
        let aliases = Dictionary(grouping: try prayerVersions(PrayerHandAlias.self), by: \.targetUID)
        for (day, hands) in Dictionary(grouping: liveHands, by: \.on) {
            if let hand = PrayerDealer.winningHand(hands, candidateUID: \.candidateUID) {
                try Self.checkPrayerDay(day)
                var entries = try resolvedPrayerHandEntries(hand, aliases: aliases)
                for index in entries.indices {
                    if let uid = entries[index].prayerUID, !uid.hasPrefix("person-card/") { entries[index].prayerUID = try canonicalPrayerUID(uid) }
                }
                input.savedHands[day] = entries
            }
        }
        for versions in Dictionary(grouping: try prayerVersions(PrayerSessionAddition.self), by: \.targetUID).values {
            let heads = try Self.prayerVersionHeads(versions)
            guard heads.count == 1, let row = heads.first, row.removedAt == nil else { continue }
            try PrayerSchema.validate(PrayerSessionAddition.self, row.payloadJSON)
            let p = try PrayerSchema.decode(PrayerSchema.Addition.self, row.payloadJSON)
            if !p.removed { input.additions[p.on, default: []].append(.init(prayerUID: try p.prayerUID.map(canonicalPrayerUID) ?? p.personUID.map { "person-card/" + $0 }, title: p.title)) }
        }
        let itemByUID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let revisions = Dictionary(grouping: try prayerVersions(PrayerAnswerRevision.self), by: \.targetUID)
        let episodes = try prayerVersions(PrayerAnswerEpisode.self)
        for episode in episodes {
            guard episode.removedAt == nil, let item = itemByUID[episode.targetUID], !item.isRemoved else { continue }
            let heads = try Self.prayerVersionHeads(revisions[episode.uid] ?? [])
            guard heads.count <= 1, heads.first?.removedAt == nil else { continue }
            let answer = try PrayerSchema.decode(PrayerSchema.Answer.self, heads.first?.payloadJSON ?? episode.payloadJSON)
            if let day = answer.on, PrayerDealer.date(day) != nil {
                input.anniversaries.append(.init(uid: episode.uid, title: item.title, answeredOn: day, prayerUID: try canonicalPrayerUID(item.id)))
            }
        }
        for item in items where !episodes.contains(where: { $0.targetUID == item.id }) && item.historyConflicts.isEmpty {
            if let day = item.prayerAnsweredOn, PrayerDealer.date(day) != nil { input.anniversaries.append(.init(uid: "legacy/" + item.id, title: item.title, answeredOn: day, prayerUID: try canonicalPrayerUID(item.id))) }
        }
        if let failure = Self.prayerReadFailures[ObjectIdentifier(context)] { throw failure }
        return input
    }

    /// A settings sheet must compare again after awaiting permission, before writing. Resolve
    /// competing versions only after the user has explicitly compared the displayed choices.
    func saveReviewedPrayerReminder(_ value: PrayerSchema.Reminder, observed: [ReminderChoice], resolving: Bool = false) throws {
        try requireHistoryNow()

        try prayerTransaction {
            let current = try prayerReminderChoices()
            guard current.sorted(by: { $0.id < $1.id }) == observed.sorted(by: { $0.id < $1.id }), current.count <= 1 || resolving else {
                throw Problem.message("Reminder settings changed. Reload and compare before saving")
            }
            if value.enabled {
                let settings = Prayers.settings(try prayerRead(PrayerSettings.self))
                guard settings.setupConfirmed && settings.firstDealConfirmed else { throw Problem.message("Confirm the shared prayer zone and first selection before enabling reminders") }
                try checkPrayerSetupReadiness(settings)
            }
            _ = try setPrayerReminderPolicy(value, from: observed.first?.id,
                                           resolving: resolving ? observed.dropFirst().map(\.id) : [])
        }
    }
}
