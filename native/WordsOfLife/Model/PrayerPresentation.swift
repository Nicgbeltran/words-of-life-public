import Foundation
import Observation
import SwiftData

extension Prayers {
    struct HandEntry: Codable, Equatable {
        var prayerUID: String?
        var title: String

        init(prayerUID: String?, title: String) {
            self.prayerUID = prayerUID
            self.title = title
        }

        private enum CodingKeys: String, CodingKey { case prayerUID, title, label }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            prayerUID = try values.decodeIfPresent(String.self, forKey: .prayerUID)
            title = try values.decodeIfPresent(String.self, forKey: .title) ?? values.decode(String.self, forKey: .label)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(prayerUID, forKey: .prayerUID)
            try values.encode(title, forKey: .title)
        }
    }

    struct HandRow: Identifiable {
        var id: String
        var entry: HandEntry
        var item: PrayerItem?
        var isPrayed: Bool
        var recordedEvent: Event? = nil
        var canCorrectPrayedDay: Bool { recordedEvent?.isLive == true }
        var canRestorePrayedRecord: Bool { recordedEvent?.isLive == false }
    }

    struct Hand {
        var on: String
        var candidateUID: String
        var rows: [HandRow]
        var alsoPrayed: [HandRow]
        var manualRows: [HandRow] = []
        /// Every other open request, for Show all requests (decision 187): others first, then his own.
        var restRows: [HandRow] = []
        var timeZoneID: String?
        var dayStart: Date?
        var dayEnd: Date?
        var savedTimeZoneLabel: String { timeZoneID ?? "Time zone not recorded" }
        var requestUIDs: Set<String> { Set(rows.compactMap { $0.entry.prayerUID }) }
        var shownRequestUIDs: Set<String> { requestUIDs.union(alsoPrayed.compactMap { $0.entry.prayerUID }).union(manualRows.compactMap { $0.entry.prayerUID }).union((rows + alsoPrayed + manualRows).compactMap { $0.item?.id }) }
        var savedValue: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return candidateUID + "/" + String(decoding: (try? encoder.encode(rows.map(\.entry))) ?? Data(), as: UTF8.self)
        }
    }

    struct Update: Equatable {
        var on: String
        var text: String
    }

    /// Loaded outside rendering, once for the shared revision/day/zone. Every prayer screen
    /// uses this same graph, hand, batched updates and note-list exclusions.
    struct Presentation {
        enum SetupState: Equatable { case confirmSharedZone, reviewFirstSelection, ready }
        let id = UUID()
        var day: String
        var settings: Settings
        var items: [PrayerItem]
        var hand: Hand
        var notePrayers: [QuestionItem]
        var latestUpdates: [String: Update]
        var anniversaries: [PrayerItem]
        var itemsByUID: [String: PrayerItem]
        var people: [Person]
        var personCardsByUID: [String: PrayerSchema.PersonCard] = [:]
        /// Older settings default the new confirmations to false. Keep their saved
        /// hands readable, and offer the same deliberate setup as a fresh study.
        var setupState: SetupState {
            if !settings.setupConfirmed || settings.removedAt != nil { return .confirmSharedZone }
            return settings.firstDealConfirmed ? .ready : .reviewFirstSelection
        }
        var hasSavedHand: Bool { !hand.candidateUID.isEmpty }
        var otherDatedAnswers: [PrayerItem] { items.filter { item in item.isAnswered && item.prayerAnsweredOn != nil && !anniversaries.contains(where: { $0.id == item.id }) } }
        var undatedAnswers: [PrayerItem] { items.filter { $0.isAnswered && $0.prayerAnsweredOn == nil } }

        func filtered(category: String?) -> Presentation {
            guard let category else { return self }
            var result = self
            result.items = items.filter { $0.details?.category == category }
            func matchesRow(_ row: HandRow) -> Bool {
                (row.item?.details?.category ?? row.entry.prayerUID.flatMap { personCardsByUID[$0]?.category }) == category
            }
            result.hand.rows = hand.rows.filter(matchesRow)
            result.hand.alsoPrayed = hand.alsoPrayed.filter(matchesRow)
            result.hand.manualRows = hand.manualRows.filter(matchesRow)
            result.notePrayers = notePrayers.filter { itemsByUID[$0.id]?.details?.category == category }
            result.anniversaries = anniversaries.filter { $0.details?.category == category }
            return result
        }

        /// A view of the saved presentation, never a new deal or a change to the cache.
        func resolvedRoute(_ route: PrayerRoute?) -> PrayerRoute? {
            guard var route else { return nil }
            if let uid = route.requestUID { route.requestUID = itemsByUID[uid]?.id ?? uid }
            return route
        }
        func filtered(for route: PrayerRoute?) -> Presentation {
            guard let route = resolvedRoute(route) else { return self }
            func matches(_ item: PrayerItem) -> Bool { route.matches(prayerUID: item.id, personUID: item.details?.personUID) }
            var result = self
            result.items = items.filter(matches)
            func matchesRow(_ row: HandRow) -> Bool {
                if let item = row.item { return matches(item) }
                guard let uid = row.entry.prayerUID, uid.hasPrefix("person-card/") else { return false }
                return route.matches(personUID: String(uid.dropFirst("person-card/".count)))
            }
            result.hand.rows = hand.rows.filter(matchesRow)
            result.hand.alsoPrayed = hand.alsoPrayed.filter(matchesRow)
            result.hand.manualRows = hand.manualRows.filter(matchesRow)
            result.anniversaries = anniversaries.filter(matches)
            result.notePrayers = notePrayers.filter { itemsByUID[$0.id].map(matches) == true }
            return result
        }
    }

    struct JustAdded: Equatable {
        let uid: String
        let title: String
    }

    @MainActor @Observable
    final class PresentationCache {
        private(set) var snapshot: Presentation?
        @ObservationIgnored private var revision: Int?
        private(set) var loadError: String?
        func retry() { revision = nil; loadError = nil }
        /// The request just added in this window (memory only, never saved): the Pray for card says
        /// where it went and offers Add to today’s session (lane prayer-plain, decision D6).
        var justAdded: JustAdded?

        /// Checking the cache only uses the saved zone and the supplied clock, never the store.
        @discardableResult
        func load(_ actions: StudyActions, revision: Int, at date: Date, preparesDay: Bool = true) throws -> Bool {
            if let snapshot, self.revision == revision,
               PrayerDealer.day(for: date, timeZoneID: snapshot.settings.timeZoneID)?.key == snapshot.day,
               !preparesDay || !snapshot.hand.candidateUID.isEmpty { return false }
            let loaded: (presentation: Presentation, didSave: Bool)
            do { loaded = try actions.prayerPresentation(at: date, preparesDay: preparesDay); loadError = nil }
            catch { loadError = error.localizedDescription; throw error }
            snapshot = loaded.presentation
            self.revision = revision
            return loaded.didSave
        }

        /// Dealing/setup changes the study once; keep the snapshot under that resulting revision.
        func recordRevision(_ revision: Int) { self.revision = revision }
        func clear() { snapshot = nil; revision = nil }
        /// Takes another cache's snapshot at this revision: the screens' just-loaded one serves the
        /// surface too, so a prayer's change reads the whole prayer graph once, not twice (lane speed-audit).
        func adopt(_ other: PresentationCache, revision: Int) {
            guard let snapshot = other.snapshot else { return }
            self.snapshot = snapshot
            self.revision = revision
            loadError = nil
        }
    }

    static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    static func subject(_ item: PrayerItem) -> String {
        switch item.details?.subjectKind {
        // the task tracker's current name wins for a linked person, so a rename there shows
        // here; the saved name stays as written (PeopleLink).
        case "person": return PeopleLink.Current.shared.name(for: item.details?.personUID)
            ?? item.details.flatMap { $0.personName.isEmpty ? nil : $0.personName } ?? "Someone"
        case "self": return "For me"
        default: return item.title
        }
    }

    /// Only exact answer anniversaries in earlier years; never infer from a note or timestamp.
    @MainActor static func onThisDay(_ items: [PrayerItem], day: String) -> [PrayerItem] {
        items.filter {
            guard $0.isAnswered, !$0.isRemoved, let answerDay = $0.prayerAnsweredOn,
                  (try? StudyActions.checkPrayerDay(answerDay)) != nil else { return false }
            return answerDay < day && answerDay.suffix(5) == day.suffix(5)
        }
    }
}

extension StudyActions {
    func prayerDay(at date: Date = .now) throws -> PrayerDealer.Day {
        let rows = try prayerRead(PrayerSettings.self)
        let zone = rows.isEmpty ? TimeZone.current.identifier : Prayers.settings(rows).timeZoneID
        guard let day = PrayerDealer.day(for: date, timeZoneID: zone) else {
            throw Problem.message("Choose the shared prayer time zone on the Prayer page")
        }
        return day
    }

    /// Keep every offline candidate. Physical copies of one immutable candidate use a stable
    /// payload tie; candidate ordering never trusts a device's clock.
    func prayerHands(on day: String) -> [PrayerHand] {
        let rows = fetch(PrayerHand.self, #Predicate { $0.on == day })
        let unique = Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { a, b in
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
            if (a.removedAt != nil) != (b.removedAt != nil) { return a.removedAt != nil ? a : b }
            return (a.candidateUID, a.entriesJSON) <= (b.candidateUID, b.entriesJSON) ? a : b
        })
        return unique.values.filter { $0.removedAt == nil }.sorted {
            ($0.candidateUID, $0.uid, $0.entriesJSON) < ($1.candidateUID, $1.uid, $1.entriesJSON)
        }
    }

    @discardableResult
    func ensurePrayerHand(at date: Date = .now) throws -> PrayerHand {
        try requireHistoryNow()

        return try prayerTransaction {
        try checkPrayerReads()
        let day = try prayerDay(at: date)
        let hands = prayerHands(on: day.key)
        if let saved = PrayerDealer.winningHand(hands, candidateUID: \.candidateUID) { return saved }
        let settings = prayerSettings()
        guard settings.setupConfirmed && settings.firstDealConfirmed else { throw Problem.message("Confirm the shared zone and review the first prayer selection") }
        try checkPrayerSetupReadiness(settings)
        let items = prayers()
        return try dealPrayerHand(day: day, settings: settings, items: items, events: prayerEvents(), at: date)
        }
    }

    func dealPrayerHand(day: PrayerDealer.Day, settings: Prayers.Settings, items: [PrayerItem],
                                events: [Prayers.Event], at date: Date) throws -> PrayerHand {
        try requireHistoryNow()

        try checkPrayerReads()
        guard settings.setupConfirmed && settings.firstDealConfirmed else { throw Problem.message("Review the first prayer selection before dealing") }
        try checkPrayerSetupReadiness(settings)
        let entries = try prayerSelectionEntries(day: day, settings: settings, items: items, events: events)
        let json = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)
        let hand = PrayerHand(on: day.key, entriesJSON: json)
        hand.createdAt = date; hand.updatedAt = date
        hand.timeZoneID = settings.timeZoneID
        if let boundaries = PrayerDealer.boundaries(day: day.key, timeZoneID: settings.timeZoneID) { hand.dayStart = boundaries.0; hand.dayEnd = boundaries.1 }
        context.insert(hand)
        log("prayer-hand-dealt", hand.uid, day.key)
        try savePrayerChanges()
        return hand
    }

    func prayerSelectionEntries(day: PrayerDealer.Day, settings: Prayers.Settings, items: [PrayerItem], events: [Prayers.Event]) throws -> [Prayers.HandEntry] {
        let projection = try PrayerMergeProjection(self)
        let history = events.filter { $0.isLive && $0.on < day.key && (try? Self.checkPrayerDay($0.on)) != nil }
        let last = Dictionary(grouping: try history.compactMap { event -> (String, String)? in
            try event.prayerUID.map { (try projection.canonical($0), event.on) }
        }, by: { $0.0 }).mapValues { $0.map { $0.1 }.max()! }
        let schedules = Dictionary(grouping: try prayerVersions(PrayerSchedule.self), by: \.targetUID)
        var candidates = try items.compactMap { item -> PrayerDealer.Candidate? in
            guard try prayerEligible(item, on: day.key), let d = item.details,
                  d.dailyEnabled, !d.isMonument, d.rank.isFinite else { return nil }
            let pin: PrayerDealer.Pin
            switch d.prayOnKind {
            case "none": pin = .none
            case "weekday":
                guard let index = Prayers.weekdays.firstIndex(of: d.prayOnValue.lowercased()) else { return nil }
                pin = .weekday(index + 1)
            case "date":
                guard (try? Self.checkPrayerDay(d.prayOnValue)) != nil else { return nil }
                pin = .date(d.prayOnValue)
            default: return nil
            }
            let resolvedPin: PrayerDealer.Pin
            if let versions = schedules[item.id], let head = try Self.prayerVersionHeads(versions).first {
                let schedule = try PrayerSchema.decode(PrayerSchema.Schedule.self, head.payloadJSON)
                resolvedPin = PrayerScheduleResolution.pin(pin, schedule: schedule, on: day.key, weekday: day.weekday)
            } else { resolvedPin = pin }
            return PrayerDealer.Candidate(uid: item.id, dealKey: d.dealKey.isEmpty ? item.id : d.dealKey,
                                          rank: d.rank, category: d.category,
                                          priority: Prayers.priorities.firstIndex(of: d.priority) ?? 1,
                                          lastPrayedOn: last[item.id], pin: resolvedPin,
                                          person: PrayerDealer.personKey(subjectKind: d.subjectKind, personUID: d.personUID))
        }
        var personTitles: [String: String] = [:]
        for versions in Dictionary(grouping: try prayerVersions(PrayerPersonCard.self), by: \.targetUID).values {
            guard let row = try Self.prayerVersionHeads(versions).first else { continue }
            let p = try PrayerSchema.decode(PrayerSchema.PersonCard.self, row.payloadJSON)
            guard !p.removed && p.dailyEnabled else { continue }
            let uid = "person-card/" + p.personUID
            personTitles[uid] = p.name
            let lastDay = history.filter { $0.personUID == p.personUID }.map(\.on).max()
            candidates.append(PrayerDealer.Candidate(uid: uid, dealKey: uid, rank: row.rank, category: p.category, priority: Prayers.priorities.firstIndex(of: p.priority) ?? 1, lastPrayedOn: lastDay, pin: .none, person: "person/" + p.personUID))
        }
        let selected = PrayerDealer.dealDaily(active: candidates, day: day.key, weekday: day.weekday,
                                         quota: settings.quota, perCategory: settings.perCategory)
        let titles = Dictionary(items.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        return selected.map { Prayers.HandEntry(prayerUID: $0, title: personTitles[$0] ?? titles[$0] ?? "Prayer") }
    }

    /// Forecast only; no settings, first-hand approval, history or evidence is written.
    func previewPrayerSelection(timeZoneID: String, quota: Int? = nil, perCategory: Int? = nil, at date: Date = .now) throws -> [Prayers.HandEntry] {
        try checkPrayerReads()
        guard let day = PrayerDealer.day(for: date, timeZoneID: timeZoneID) else { throw Problem.message("Choose a shared time zone") }
        if let saved = PrayerDealer.winningHand(prayerHands(on: day.key), candidateUID: \.candidateUID) {
            return try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(saved.entriesJSON.utf8))
        }
        var settings = prayerSettings(); settings.timeZoneID = timeZoneID
        if let quota { settings.quota = quota }; if let perCategory { settings.perCategory = perCategory }
        let entries = try prayerSelectionEntries(day: day, settings: settings, items: prayers(), events: prayerEvents())
        if let error = Self.prayerReadFailures[ObjectIdentifier(context)] { throw error }
        return entries
    }

    /// Read only: unresolved/removed entries retain their title snapshots and positions.
    func prayerHand(on day: String) -> Prayers.Hand? {
        do { return try resolvePrayerHand(on: day, hands: prayerHands(on: day), items: prayers(), events: prayerEvents(on: day, includeRemoved: true)) }
        catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error; return nil }
    }

    func resolvePrayerHand(on day: String, hands: [PrayerHand], items allItems: [PrayerItem],
                                   events: [Prayers.Event]) throws -> Prayers.Hand? {
        guard let winner = PrayerDealer.winningHand(hands, candidateUID: \.candidateUID) else { return nil }
        let projection = try PrayerMergeProjection(self)
        var items = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for uid in projection.redirects.keys { items[uid] = items[try projection.canonical(uid)] }
        let prayed = Set(try events.filter { $0.on == day && $0.isLive }.compactMap { event in
            try event.prayerUID.map { try projection.canonical($0) } ?? event.personUID.map { "person-card/" + $0 }
        })
        func canonical(_ target: String?) -> String? { target.flatMap { try? projection.canonical($0) } }
        func entries(_ hand: PrayerHand) -> [Prayers.HandEntry] {
            (try? JSONDecoder().decode([Prayers.HandEntry].self, from: Data(hand.entriesJSON.utf8))) ?? []
        }
        let winningEntries = try resolvedPrayerHandEntries(winner)
        var seen = Set(winningEntries.compactMap { canonical($0.prayerUID) })
        // Pre-index today's events by canonical prayer UID and person-card key (O(1) per row).
        var bestByCanonical: [String: Prayers.Event] = [:]
        var bestByPersonCard: [String: Prayers.Event] = [:]
        func betterEvent(_ a: Prayers.Event, _ b: Prayers.Event) -> Bool {
            if a.isLive != b.isLive { return a.isLive }
            return a.id < b.id
        }
        for event in events where event.on == day {
            if let key = canonical(event.prayerUID) {
                if let existing = bestByCanonical[key] { if betterEvent(event, existing) { bestByCanonical[key] = event } }
                else { bestByCanonical[key] = event }
            }
            if let personKey = event.personUID.map({ "person-card/" + $0 }) {
                if let existing = bestByPersonCard[personKey] { if betterEvent(event, existing) { bestByPersonCard[personKey] = event } }
                else { bestByPersonCard[personKey] = event }
            }
        }
        func recordedEvent(_ target: String?) -> Prayers.Event? {
            guard let target else { return nil }
            let byCanon = canonical(target).flatMap { bestByCanonical[$0] }
            let byPerson = bestByPersonCard[target]
            switch (byCanon, byPerson) {
            case (let a?, let b?): return betterEvent(a, b) ? a : b
            case (let a?, nil): return a
            case (nil, let b?): return b
            case (nil, nil): return nil
            }
        }
        let rows = winningEntries.enumerated().map { index, entry in
            Prayers.HandRow(id: "\(winner.candidateUID)/\(index)", entry: entry,
                            item: entry.prayerUID.flatMap { items[$0] }, isPrayed: canonical(entry.prayerUID).map(prayed.contains) ?? false, recordedEvent: recordedEvent(entry.prayerUID))
        }
        var also: [Prayers.HandRow] = []
        for hand in hands where hand.candidateUID != winner.candidateUID {
            for entry in entries(hand) {
                guard let uid = entry.prayerUID, let resolved = canonical(uid), prayed.contains(resolved), seen.insert(resolved).inserted else { continue }
                also.append(Prayers.HandRow(id: "also/\(uid)", entry: entry, item: items[uid], isPrayed: true, recordedEvent: recordedEvent(entry.prayerUID)))
            }
        }
        for event in events where event.on == day && event.isLive {
            let uid = event.prayerUID ?? event.personUID.map { "person-card/" + $0 }
            guard let uid, let resolved = canonical(uid), seen.insert(resolved).inserted else { continue }
            let title = items[uid]?.title ?? event.prayerUID.flatMap { questionFlag($0)?.label }
                ?? (event.prayerUID == nil ? "Prayer for this person" : "Request not here")
            let entry = Prayers.HandEntry(prayerUID: uid, title: title)
            also.append(Prayers.HandRow(id: "also/" + event.id, entry: entry, item: items[uid], isPrayed: true, recordedEvent: event))
        }
        also.sort { ($0.entry.prayerUID ?? "") < ($1.entry.prayerUID ?? "") }
        let additions = try prayerSessionAdditions(on: day)
        let manualRows = additions.enumerated().map { index, p in
            let target = p.prayerUID ?? p.personUID.map { "person-card/" + $0 }
            return Prayers.HandRow(id: "manual/\(index)/\(target ?? "")", entry: .init(prayerUID: target, title: p.title), item: target.flatMap { items[$0] }, isPrayed: canonical(target).map(prayed.contains) ?? false, recordedEvent: recordedEvent(target))
        }
        let shown = seen.union(manualRows.compactMap { canonical($0.entry.prayerUID) })
        let restRows = allItems.filter { item in
            item.details != nil && !shown.contains(item.id) && ((try? prayerEligible(item, on: day)) ?? false)
        }.sorted { a, b in
            let aMine = a.details?.subjectKind == "self", bMine = b.details?.subjectKind == "self"
            if aMine != bMine { return !aMine }
            return (a.title.localizedLowercase, a.id) < (b.title.localizedLowercase, b.id)
        }.map { item in
            Prayers.HandRow(id: "rest/" + item.id, entry: .init(prayerUID: item.id, title: item.title), item: item,
                            isPrayed: prayed.contains(item.id), recordedEvent: recordedEvent(item.id))
        }
        return Prayers.Hand(on: day, candidateUID: winner.candidateUID, rows: rows, alsoPrayed: also,
                           manualRows: manualRows, restRows: restRows, timeZoneID: winner.timeZoneID, dayStart: winner.dayStart, dayEnd: winner.dayEnd)
    }

    func todayNotePrayers(on day: String) -> [QuestionItem] {
        let shown = prayerHand(on: day)?.shownRequestUIDs ?? []
        return allPrayers().filter { !shown.contains($0.id) }.compactMap(\.questionItem)
    }

    func prayerPresentation(at date: Date, preparesDay: Bool = true) throws -> (presentation: Prayers.Presentation, didSave: Bool) {
        if preparesDay {
            try requireHistoryNow()
            return try prayerTransaction { try readPrayerPresentation(at: date, preparesDay: true) }
        }
        // Reading a surface must not save or roll back another editor's pending changes.
        Self.prayerReadFailures.removeValue(forKey: ObjectIdentifier(context))
        let result = try readPrayerPresentation(at: date, preparesDay: false)
        if let failure = Self.prayerReadFailures[ObjectIdentifier(context)] { throw failure }
        return result
    }

    private func readPrayerPresentation(at date: Date, preparesDay: Bool) throws -> (presentation: Prayers.Presentation, didSave: Bool) {
        try checkPrayerReads(includeEvents: false)
        let settingsRows = try prayerRead(PrayerSettings.self)
        var settings = Prayers.settings(settingsRows)
        if settingsRows.isEmpty { settings.timeZoneID = TimeZone.current.identifier }
        var didSave = false
        if preparesDay {
            guard settings.setupConfirmed && settings.removedAt == nil else { throw Problem.message("Confirm your shared prayer time zone before the first selection") }
        }
        guard let day = PrayerDealer.day(for: date, timeZoneID: settings.timeZoneID) else {
            throw Problem.message("Choose the shared prayer time zone on the Prayer page")
        }
        // One full prayer graph and event read, reused for dealing, ticks, requests and notes.
        let projection = try PrayerMergeProjection(self)
        let all = prayers()
        let canonicalItems = try all.filter { try projection.canonical($0.id) == $0.id }
        let items = canonicalItems.filter { !$0.isAnswered }.sorted { ($0.since, $0.id) > ($1.since, $1.id) }
            + canonicalItems.filter(\.isAnswered).sorted { ($0.answeredOn ?? .distantPast, $0.id) > ($1.answeredOn ?? .distantPast, $1.id) }
        var hands = prayerHands(on: day.key)
        // A saved hand needs only today's logical events, including cancellations for recovery.
        // Read historical evidence only when Prayer deliberately creates a new selection.
        let events = hands.isEmpty && preparesDay ? prayerEvents(includeRemoved: true) : prayerEvents(on: day.key, includeRemoved: true)
        if hands.isEmpty && preparesDay {
            guard settings.firstDealConfirmed else { throw Problem.message("Review and confirm your first prayer selection") }
            hands.append(try dealPrayerHand(day: day, settings: settings, items: all, events: events, at: date))
            didSave = true
        }
        for hand in hands {
            _ = try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(hand.entriesJSON.utf8))
        }
        let hand = try resolvePrayerHand(on: day.key, hands: hands, items: all, events: events)
            ?? Prayers.Hand(on: day.key, candidateUID: "", rows: [], alsoPrayed: [])
        // Resolve physical update copies in one batch fetch before choosing the latest dated update per request.
        var latest: [String: Prayers.Update] = [:]
        var latestDays: [String: String] = [:]
        let allUpdates = try prayerRead(PrayerUpdate.self)
        if !allUpdates.isEmpty {
            let amendmentsByUpdate = Dictionary(grouping: try prayerVersions(PrayerUpdateAmendment.self), by: \.targetUID)
            let uniqueUpdates = Dictionary(allUpdates.map { ($0.uid, $0) }, uniquingKeysWith: { a, b in
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
                if (a.removedAt != nil) != (b.removedAt != nil) { return a.removedAt != nil ? a : b }
                return (a.on, a.text) <= (b.on, b.text) ? a : b
            })
            let updatesByPrayer = Dictionary(grouping: uniqueUpdates.values, by: \.prayerUID)
            for (uid, rows) in updatesByPrayer {
                var devs: [(String, PrayerSchema.Development)] = []
                for row in rows {
                    let heads = try Self.prayerVersionHeads(amendmentsByUpdate[row.uid] ?? [])
                    let p = try heads.first.map { try PrayerSchema.decode(PrayerSchema.Development.self, $0.payloadJSON) }
                        ?? PrayerSchema.Development(on: row.on, text: row.text, removed: row.removedAt != nil)
                    if !p.removed { devs.append((row.uid, p)) }
                }
                devs.sort { ($0.1.on, $0.0) < ($1.1.on, $1.0) }
                let target = try projection.canonical(uid)
                for (_, update) in devs {
                    if update.on >= latestDays[target, default: ""] {
                        latest[target] = Prayers.Update(on: update.on, text: update.text); latestDays[target] = update.on
                    }
                }
            }
        }
        let notes = items.filter { !hand.shownRequestUIDs.contains($0.id) }.compactMap(\.questionItem)
        let people = Prayers.people(in: items, priorNames: prayerPriorNames())
        var byUID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        for uid in projection.redirects.keys { byUID[uid] = byUID[try projection.canonical(uid)] }
        return (Prayers.Presentation(day: day.key, settings: settings, items: items, hand: hand,
                                    notePrayers: notes, latestUpdates: latest, anniversaries: Prayers.onThisDay(items, day: day.key),
                                    itemsByUID: byUID, people: people, personCardsByUID: try readablePersonPrayerCards()), didSave)
    }

    /// Validate the editor before any revision or metadata mutation takes place.
    func validatePrayerRequest(_ request: Prayers.Request) throws -> Prayers.Request { try checkedPrayer(request) }
}
