import Foundation

struct PrayerReminderDigestRoute: Identifiable { var on: String; var id: String { on } }

/// Private digest values stay inside the app. Only Delivery goes to UserNotifications.
enum PrayerReminders {
    static let prefix = AppIdentity.prayerDigestPrefix
    static let horizon = 30 // finite, refreshed on launch, saves, imports and while open
    static let notificationTitle = "Words of Life"
    static let notificationBody = "A quiet moment for prayer, when it suits you."
    static let privacyDescription = "Notifications: Prayer reminders start off. When enabled, one chosen device receives a small daily digest with generic lock-screen words, no names or prayer writing, sound or badge. Sensitive answer anniversaries require an individual, one-time choice."

    struct Request: Equatable {
        var candidate: PrayerDealer.Candidate
        var title: String
        var dailyEnabled = true
        var resumeOn: String?
        var schedule: PrayerSchema.Schedule?
        var importantDays: [String] = []
        func eligible(on day: String) -> Bool { resumeOn.map { $0 <= day } ?? true }
    }
    struct Anniversary: Equatable, Identifiable {
        var uid: String
        var title: String
        var answeredOn: String
        var prayerUID: String? = nil
        var id: String { uid }
    }
    /// An occurrence UID freezes one chosen day. Bare legacy UIDs never authorize recurrence.
    struct Occurrence: Codable, Equatable {
        var anniversaryUID: String
        var on: String
        var uid: String {
            "once/" + on + "/" + Data(anniversaryUID.utf8).base64EncodedString()
        }
        init(anniversaryUID: String, on: String) { self.anniversaryUID = anniversaryUID; self.on = on }
        init?(uid: String) {
            let pieces = uid.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
            guard pieces.count == 3, pieces[0] == "once", PrayerDealer.date(String(pieces[1])) != nil,
                  let data = Data(base64Encoded: String(pieces[2])), let source = String(data: data, encoding: .utf8), !source.isEmpty else { return nil }
            anniversaryUID = source; on = String(pieces[1])
        }
    }
    struct Entry: Equatable, Identifiable {
        enum Kind: String { case prayer, advance, anniversary }
        var uid: String
        var title: String
        var on: String
        var kind: Kind
        var prayerUID: String? = nil
        var id: String { kind.rawValue + "/" + uid + "/" + on }
    }
    struct Digest: Equatable {
        var day: String
        var entries: [Entry]
        var delivery: Delivery
    }
    struct Delivery: Equatable {
        var id: String
        var fireDate: Date
        var timeZoneID: String
    }
    struct Input {
        var policy = PrayerSchema.Reminder()
        var settings = Prayers.Settings()
        var requests: [Request] = []
        var anniversaries: [Anniversary] = []
        var savedHands: [String: [Prayers.HandEntry]] = [:]
        var additions: [String: [Prayers.HandEntry]] = [:]
        var prayed: [String: Set<String>] = [:]
    }

    static func calendar(_ zone: String) -> Calendar? {
        guard let tz = TimeZone(identifier: zone) else { return nil }
        var c = Calendar(identifier: .gregorian); c.timeZone = tz; c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }
    static func offset(_ day: String, by days: Int) -> String? {
        guard let date = PrayerDealer.date(day), let c = calendar("UTC"),
              let next = c.date(byAdding: .day, value: days, to: date) else { return nil }
        return PrayerDealer.day(for: next, timeZoneID: "UTC")?.key
    }
    static func nextOccurrence(_ anniversary: Anniversary, from day: String) -> Occurrence? {
        guard PrayerDealer.date(anniversary.answeredOn) != nil, PrayerDealer.date(day) != nil,
              let year = Int(day.prefix(4)), let originalYear = Int(anniversary.answeredOn.prefix(4)) else { return nil }
        // February 29 stays February 29; skip years without that exact day.
        for y in max(year, originalYear + 1)...(max(year, originalYear + 1) + 8) {
            let candidate = String(format: "%04d", y) + "-" + anniversary.answeredOn.suffix(5)
            if candidate >= day, PrayerDealer.date(candidate) != nil { return Occurrence(anniversaryUID: anniversary.uid, on: candidate) }
        }
        return nil
    }

    /// Index committed evidence once per snapshot, rather than scanning every history day
    /// for every request on every day of a forecast.
    struct Prepared {
        let input: Input
        let requests: [Request]
        let titles: [String: String]
        let anniversaries: [String: Anniversary]
        let prayedDays: [String: [String]]
        init(_ input: Input) {
            self.input = input
            requests = input.requests.sorted { $0.candidate.uid < $1.candidate.uid }
            titles = Dictionary(input.requests.map { ($0.candidate.uid, $0.title) }, uniquingKeysWith: { a, _ in a })
            anniversaries = Dictionary(input.anniversaries.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            var history: [String: [String]] = [:]
            for (day, uids) in input.prayed {
                for uid in uids { history[uid, default: []].append(day) }
            }
            prayedDays = history.mapValues { $0.sorted() }
        }
        func lastPrayed(_ uid: String, before day: String) -> String? {
            let days = prayedDays[uid] ?? []
            var lower = 0, upper = days.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if days[middle] < day { lower = middle + 1 } else { upper = middle }
            }
            return lower > 0 ? days[lower - 1] : nil
        }
    }

    /// No store writes, dealing, evidence or backlog. Every day is independently bounded.
    static func plan(_ input: Input, deviceID: String, now: Date, days: Int = horizon) -> [Digest] {
        guard let today = PrayerDealer.day(for: now, timeZoneID: input.settings.timeZoneID)?.key else { return [] }
        return forecast(Prepared(input), policy: input.policy, deviceID: deviceID, day: today, days: days)
            .filter { $0.delivery.fireDate > now }
    }

    /// Includes today's scheduled time even after it elapsed. The memoised caller filters at
    /// the supplied instant, so passing that time does not require rebuilding the forecast.
    fileprivate static func forecast(_ prepared: Prepared, policy p: PrayerSchema.Reminder,
                                      deviceID: String, day today: String, days: Int) -> [Digest] {
        let input = prepared.input, settings = input.settings
        guard p.enabled, !deviceID.isEmpty, p.ownerDeviceID == deviceID,
              (0...23).contains(p.hour), (0...59).contains(p.minute), (1...10).contains(p.maximum),
              (0...365).contains(p.leadDays), settings.setupConfirmed, settings.firstDealConfirmed,
              let c = calendar(settings.timeZoneID) else { return [] }
        var notices: [String: [Entry]] = [:]
        for uid in Set(p.selectedAnniversaryUIDs).sorted() {
            guard let occurrence = Occurrence(uid: uid), let a = prepared.anniversaries[occurrence.anniversaryUID],
                  occurrence.on > a.answeredOn, occurrence.on.suffix(5) == a.answeredOn.suffix(5),
                  let day = offset(occurrence.on, by: -p.leadDays) else { continue }
            notices[day, default: []].append(Entry(uid: a.uid, title: a.title, on: occurrence.on, kind: .anniversary, prayerUID: a.prayerUID))
        }
        for request in prepared.requests {
            for date in Set(request.importantDays).sorted() where date >= today && request.eligible(on: date) {
                if let day = offset(date, by: -p.leadDays) {
                    notices[day, default: []].append(Entry(uid: request.candidate.uid, title: request.title, on: date, kind: .advance))
                }
            }
        }
        return (0..<max(0, min(days, horizon))).compactMap { delta in
            guard let day = offset(today, by: delta), let bounds = PrayerDealer.boundaries(day: day, timeZoneID: settings.timeZoneID),
                  let fire = c.date(bySettingHour: p.hour, minute: p.minute, second: 0, of: bounds.0,
                                    matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward),
                  fire < bounds.1, let weekday = PrayerDealer.day(for: bounds.0, timeZoneID: settings.timeZoneID)?.weekday else { return nil }
            var entries = notices[day] ?? []
            let selected: [Prayers.HandEntry]
            if let saved = input.savedHands[day] { selected = saved }
            else {
                let candidates = prepared.requests.filter { $0.dailyEnabled && $0.eligible(on: day) }.map { request in
                    let candidate = request.candidate
                    return PrayerDealer.Candidate(uid: candidate.uid, dealKey: candidate.dealKey, rank: candidate.rank,
                                                  category: candidate.category, priority: candidate.priority,
                                                  lastPrayedOn: prepared.lastPrayed(candidate.uid, before: day) ?? candidate.lastPrayedOn,
                                                  pin: PrayerScheduleResolution.pin(candidate.pin, schedule: request.schedule, on: day, weekday: weekday),
                                                  person: candidate.person)
                }
                selected = PrayerDealer.dealDaily(active: candidates, day: day, weekday: weekday, quota: settings.quota, perCategory: settings.perCategory)
                    .map { Prayers.HandEntry(prayerUID: $0, title: prepared.titles[$0] ?? "Prayer") }
            }
            let rows = selected + (input.additions[day] ?? [])
            let eligible = Set(prepared.requests.filter { $0.eligible(on: day) }.map { $0.candidate.uid })
            for row in rows {
                guard let uid = row.prayerUID, eligible.contains(uid), input.prayed[day]?.contains(uid) != true else { continue }
                entries.append(Entry(uid: uid, title: row.title, on: day, kind: .prayer))
            }
            // An answer episode and a reopened request share one slot. Keep the first entry:
            // explicitly selected anniversaries, then dated notices, then the saved/forecast hand.
            var seen = Set<String>()
            entries = entries.filter { seen.insert($0.prayerUID ?? $0.uid).inserted }.prefix(p.maximum).map { $0 }
            guard !entries.isEmpty else { return nil }
            return Digest(day: day, entries: entries, delivery: Delivery(id: prefix + day, fireDate: fire, timeZoneID: c.timeZone.identifier))
        }
    }
}

/// Separate instances for the shared scheduler and a settings draft. Only committed values
/// enter the cache, keyed by the prayer revision; previews never read the store while drawing.
@MainActor final class PrayerReminderPlanCache {
    private struct Key: Equatable {
        var policy: PrayerSchema.Reminder
        var deviceID: String
        var day: String
        var days: Int
    }
    private var revision: String?
    private var prepared: PrayerReminders.Prepared?
    private var forecasts: [(key: Key, value: [PrayerReminders.Digest])] = []
    private(set) var loads = 0
    private(set) var plans = 0

    func clear() { revision = nil; prepared = nil; forecasts = [] }
    @discardableResult
    func load(revision: String, read: () throws -> PrayerReminders.Input) throws -> PrayerReminders.Input {
        if self.revision == revision, let prepared { return prepared.input }
        clear()
        let input = try read()
        prepared = PrayerReminders.Prepared(input); self.revision = revision; loads += 1
        return input
    }
    func plan(policy: PrayerSchema.Reminder? = nil, deviceID: String, now: Date,
              days: Int = PrayerReminders.horizon) -> [PrayerReminders.Digest] {
        guard let prepared, let day = PrayerDealer.day(for: now, timeZoneID: prepared.input.settings.timeZoneID)?.key else { return [] }
        let key = Key(policy: policy ?? prepared.input.policy, deviceID: deviceID, day: day, days: max(0, min(days, PrayerReminders.horizon)))
        let value: [PrayerReminders.Digest]
        if let saved = forecasts.first(where: { $0.key == key }) { value = saved.value }
        else {
            value = PrayerReminders.forecast(prepared, policy: key.policy, deviceID: deviceID, day: day, days: key.days)
            forecasts.append((key, value)); plans += 1
            if forecasts.count > 8 { forecasts.removeFirst() }
        }
        return value.filter { $0.delivery.fireDate > now }
    }
}
