import Foundation
import SwiftData

/// UI-free choices shared by Prayer's page, history, editors and selected exports.
enum PrayerUI {
    enum Sort: String, CaseIterable, Codable { case title, person, created, lastPrayed, priority }
    struct Filter: Equatable, Codable {
        var search = ""
        var status = "all"
        var category = "all"
        var priority = "all"
        var person = "all"
        var schedule = "all"
        var source = "all"
        var sort: Sort = .person
        var isEmpty: Bool { self == Filter() }
    }
    static func request(_ item: PrayerItem) -> Prayers.Request { Prayers.request(for: item) }
    static func heading(_ item: PrayerItem) -> String {
        let subject = Prayers.subject(item)
        return subject == item.title ? item.title : subject + " · " + item.title
    }
    static func metadata(_ item: PrayerItem) -> String {
        guard let d = item.details else { return "From a note · outside daily rotation" }
        let pin = d.prayOnKind == "none" ? "No fixed day" : "Always include on " + d.prayOnValue.capitalized
        return [PrayerWU2.stateLabel(PrayerWU2.state(item)), d.category.capitalized, d.priority.capitalized + " priority", pin,
                d.dailyEnabled ? "In daily rotation" : "Outside daily rotation"].joined(separator: " · ")
    }
    static func validation(_ value: Prayers.Request) -> String? {
        if value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "A request title is required." }
        if value.title.count > Questions.labelLimit { return "Keep the title to \(Questions.labelLimit) characters." }
        if value.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Request words are required." }
        if value.body.count > Prayers.bodyLimit { return "Keep the request to \(Prayers.bodyLimit) characters." }
        if value.subjectKind == "person", PrayerRoute.name(value.personName) == nil { return "Choose someone or write their name (up to 300 characters)." }
        return nil
    }
    /// Used only by the picker setter. Loading saved/recovered fields never selects a new pin.
    static func selectingPin(_ input: Prayers.Request, kind: String, today: String) -> Prayers.Request {
        guard kind != input.prayOnKind else { return input }
        var value = input
        value.prayOnKind = kind
        value.prayOnValue = kind == "weekday" ? "monday" : kind == "date" ? today : ""
        return value
    }
    static func date(_ key: String, zone: String) -> Date? {
        guard let tz = TimeZone(identifier: zone) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        guard let result = f.date(from: key), f.string(from: result) == key else { return nil }
        return result
    }
    static func nextDay(_ key: String, offset: Int, zone: String) -> String? {
        guard let start = date(key, zone: zone), let tz = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = tz
        return calendar.date(byAdding: .day, value: offset, to: start).flatMap { PrayerDealer.day(for: $0, timeZoneID: zone)?.key }
    }
    struct TimelineEntry: Identifiable, Codable, Equatable {
        var id: String
        var kind: String
        var day: String
        var text: String
        var removed = false
        var originalPrayerUID: String?
        var originalPersonUID: String?
    }
    struct HandSnapshot: Identifiable, Equatable, Codable {
        var id: String
        var candidate: String
        var day: String
        var source: String
        var entries: [Prayers.HandEntry]
        var problem: String?
    }
    struct Data {
        var updates: [String: [TimelineEntry]] = [:]
        var revisions: [String: [TimelineEntry]] = [:]
        var heads: [String: [String]] = [:]
        var events: [Prayers.Event] = []
        var changes: [String: [TimelineEntry]] = [:]
        var answers: [String: [TimelineEntry]] = [:]
        var hands: [HandSnapshot] = []
        var removed: [PrayerItem] = []
        var richerSchedules = Set<String>()
        func identities(for uid: String) -> Set<String> {
            if let direct = mergedUIDs[uid] { return direct }
            if let canon = canonicalByUID[uid], let set = mergedUIDs[canon] { return set }
            return mergedUIDs.first(where: { $0.value.contains(uid) })?.value ?? [uid]
        }
        func canonicalUID(for uid: String) -> String {
            canonicalByUID[uid] ?? mergedUIDs.first(where: { $0.value.contains(uid) })?.key ?? uid
        }
        var mergedUIDs: [String: Set<String>] = [:]
        var canonicalByUID: [String: String] = [:]
        var liveEventDaysByCanonical: [String: Set<String>] = [:]
        var rotationEvents: [Prayers.Event] {
            let canonical: [String: String]
            if !canonicalByUID.isEmpty || mergedUIDs.isEmpty { canonical = canonicalByUID }
            else {
                var map: [String: String] = [:]
                for (destination, sources) in mergedUIDs { for uid in sources { map[uid] = destination } }
                canonical = map
            }
            return events.map { event in
                var result = event
                if let uid = result.prayerUID { result.prayerUID = canonical[uid] ?? uid }
                return result
            }
        }
        func hasPrayerEvidence(_ uid: String, on day: String) -> Bool {
            if !liveEventDaysByCanonical.isEmpty {
                return liveEventDaysByCanonical[canonicalUID(for: uid)]?.contains(day) ?? false
            }
            let sources = identities(for: uid)
            return events.contains { $0.isLive && $0.on == day && $0.prayerUID.map(sources.contains) == true }
        }
        func timeline(_ item: PrayerItem) -> [TimelineEntry] {
            let sources = mergedUIDs[item.id] ?? [item.id]
            var all: [TimelineEntry] = []
            for uid in sources.sorted() {
                let rows = updates[uid, default: []] + revisions[uid, default: []] + changes[uid, default: []] + answers[uid, default: []]
                all += rows.map { row in
                    var result = row
                    if uid != item.id { result.kind += " · original request " + uid; result.originalPrayerUID = uid }
                    return result
                }
            }
            all += events.filter { $0.prayerUID.map(sources.contains) == true }.map {
                TimelineEntry(id: $0.id, kind: "Prayer recorded (\($0.evidence))", day: $0.on, text: "", removed: !$0.isLive)
            }
            if sources.allSatisfy({ answers[$0, default: []].isEmpty }) && (item.isAnswered || !item.answer.isEmpty) {
                all.append(.init(id: "answer/" + item.id, kind: item.isAnswered ? "Current answer" : "Earlier answer story", day: item.prayerAnsweredOn ?? "Unknown day", text: item.answer))
            }
            return all.sorted { ($0.day, $0.id) > ($1.day, $1.id) }
        }
        func selected(_ items: [PrayerItem], filter: Filter) -> [PrayerItem] {
            let trimmed = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
            let terms = trimmed.isEmpty ? [] : trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).split(whereSeparator: \.isWhitespace).map(String.init)
            let selected = items.filter { item in
                let d = item.details
                let state = PrayerWU2.state(item)
                guard filter.status == "all" || state == filter.status,
                      filter.category == "all" || d?.category == filter.category,
                      filter.priority == "all" || d?.priority == filter.priority,
                      filter.person == "all" || (d?.personUID ?? "name/" + (d?.personName ?? "")) == filter.person,
                      filter.schedule == "all" || (filter.schedule == "richer" ? richerSchedules.contains(item.id) : d?.prayOnKind == filter.schedule),
                      filter.source == "all" || item.kind.rawValue == filter.source else { return false }
                guard !terms.isEmpty else { return true }
                let sources = identities(for: item.id).sorted()
                let developments = sources.flatMap { updates[$0, default: []] }.filter { !$0.removed }.map(\.text)
                let answerHistory = sources.flatMap { answers[$0, default: []] }.map(\.text)
                let text = ([item.title, d?.personName ?? "", d?.body ?? "", item.answer] + developments + answerHistory).joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                return terms.allSatisfy { text.contains($0) }
            }
            let lastPrayed: [String: String]
            if filter.sort == .lastPrayed {
                var latest: [String: String] = [:]
                for event in events where event.isLive {
                    guard let rawUID = event.prayerUID else { continue }
                    let uid = canonicalUID(for: rawUID)
                    if let current = latest[uid] { if event.on > current { latest[uid] = event.on } }
                    else { latest[uid] = event.on }
                }
                lastPrayed = latest
            } else { lastPrayed = [:] }
            return selected.sorted { a, b in
                switch filter.sort {
                case .title: return (a.title.localizedLowercase, a.id) < (b.title.localizedLowercase, b.id)
                case .person: return (Prayers.subject(a).localizedLowercase, a.title.localizedLowercase, a.id) < (Prayers.subject(b).localizedLowercase, b.title.localizedLowercase, b.id)
                case .created:
                    let ad = a.details?.createdOn ?? ""; let bd = b.details?.createdOn ?? ""
                    if ad != bd { return ad > bd }; return (a.since, a.id) > (b.since, b.id)
                case .lastPrayed:
                    let ad = lastPrayed[a.id] ?? ""
                    let bd = lastPrayed[b.id] ?? ""
                    return (ad, a.id) < (bd, b.id)
                case .priority:
                    let ap = Prayers.priorities.firstIndex(of: a.details?.priority ?? "normal") ?? 1
                    let bp = Prayers.priorities.firstIndex(of: b.details?.priority ?? "normal") ?? 1
                    return (ap, a.title, a.id) < (bp, b.title, b.id)
                }
            }
        }
    }
    @MainActor static func load(_ actions: StudyActions) throws -> Data {
        // Fail visibly before calling legacy graph helpers that turn fetch errors into []: a count
        // throws as a fetch does, without reading every row (lane speed-audit).
        _ = try actions.context.fetchCount(FetchDescriptor<QuestionFlag>())
        _ = try actions.context.fetchCount(FetchDescriptor<PrayerDetails>())
        _ = try actions.context.fetchCount(FetchDescriptor<Note>())
        _ = try actions.context.fetchCount(FetchDescriptor<NoteRevision>())
        _ = try actions.context.fetchCount(FetchDescriptor<PrayerSettings>())
        let revisions = try actions.context.fetch(FetchDescriptor<PrayerRevision>())
        let updates = try actions.context.fetch(FetchDescriptor<PrayerUpdate>())
        let events = try actions.resolvedPrayerEvents()
        let hands = try actions.context.fetch(FetchDescriptor<PrayerHand>())
        // Only the prayers' history (the loop below keeps those alone; every event was read before).
        let history = try actions.context.fetch(FetchDescriptor<HistoryEvent>(predicate: #Predicate { $0.kind.starts(with: "prayer-") }))
        var result = Data()
        for (uid, rows) in Dictionary(grouping: try actions.prayerVersions(PrayerSchedule.self), by: \.targetUID) {
            for head in try StudyActions.prayerVersionHeads(rows) {
                let schedule = try PrayerSchema.decode(PrayerSchema.Schedule.self, head.payloadJSON)
                if !schedule.weekdays.isEmpty || schedule.everyDays != nil || schedule.dailyFrom != nil { result.richerSchedules.insert(uid) }
            }
        }
        let uniqueUpdates = Dictionary(updates.map { ($0.uid, $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
        let amendments = Dictionary(grouping: try actions.prayerVersions(PrayerUpdateAmendment.self), by: \.targetUID)
        for update in uniqueUpdates.values {
            let versions = amendments[update.uid, default: []]
            let heads = try StudyActions.prayerVersionHeads(versions)
            let current = try heads.first.map { try PrayerSchema.decode(PrayerSchema.Development.self, $0.payloadJSON) }
                ?? PrayerSchema.Development(on: update.on, text: update.text, removed: update.removedAt != nil)
            result.updates[update.prayerUID, default: []].append(.init(id: update.uid, kind: "Development", day: current.on, text: current.text, removed: current.removed))
            if !versions.isEmpty {
                result.changes[update.prayerUID, default: []].append(.init(id: "original/" + update.uid, kind: "Original development", day: update.on, text: update.text, removed: update.removedAt != nil))
                for version in versions {
                    let value = try PrayerSchema.decode(PrayerSchema.Development.self, version.payloadJSON)
                    result.changes[update.prayerUID, default: []].append(.init(id: version.uid, kind: heads.count > 1 && heads.contains(where: { $0.uid == version.uid }) ? "Development correction · needs review" : "Development correction", day: value.on, text: value.text, removed: value.removed))
                }
            }
        }
        let answerRevisions = Dictionary(grouping: try actions.prayerVersions(PrayerAnswerRevision.self), by: \.targetUID)
        for episode in try actions.prayerVersions(PrayerAnswerEpisode.self) {
            let original = try PrayerSchema.decode(PrayerSchema.Answer.self, episode.payloadJSON)
            result.answers[episode.targetUID, default: []].append(.init(id: "episode/" + episode.uid, kind: "Answer episode", day: original.on ?? "Unknown day", text: original.text))
            let episodeRevisions = answerRevisions[episode.uid, default: []]
            let episodeHeads = try StudyActions.prayerVersionHeads(episodeRevisions)
            for revision in episodeRevisions {
                let value = try PrayerSchema.decode(PrayerSchema.Answer.self, revision.payloadJSON)
                result.answers[episode.targetUID, default: []].append(.init(id: "answer-revision/" + revision.uid, kind: episodeHeads.count > 1 && episodeHeads.contains(where: { $0.uid == revision.uid }) ? "Answer revision · needs review" : "Answer revision", day: value.on ?? "Unknown day", text: value.text))
            }
        }
        for version in try actions.prayerVersions(PrayerStateChange.self) {
            let value = try PrayerSchema.decode(PrayerSchema.State.self, version.payloadJSON)
            result.changes[version.targetUID, default: []].append(.init(id: version.uid, kind: "State: " + PrayerWU2.stateLabel(value.state), day: value.on ?? (StudyExport.iso(version.createdAt) as? String ?? ""), text: value.explanation + (value.resumeOn.map { " · Resume on " + $0 } ?? "")))
        }
        for (uid, rows) in Dictionary(grouping: revisions, by: \.prayerUID) {
            result.heads[uid] = StudyActions.prayerHeads(among: rows).map(\.uid)
            let unique = Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { $0.at >= $1.at ? $0 : $1 })
            result.revisions[uid] = unique.values.map { .init(id: $0.uid, kind: "Request revision" + ($0.author.isEmpty ? "" : " · " + $0.author), day: StudyExport.iso($0.at) as? String ?? "", text: $0.body) }
        }
        result.events = events
        for h in history where h.kind.hasPrefix("prayer-") {
            result.changes[h.itemUID, default: []].append(.init(id: h.uid, kind: h.kind.replacingOccurrences(of: "prayer-", with: "").replacingOccurrences(of: "-", with: " ").capitalized, day: StudyExport.iso(h.at) as? String ?? "", text: h.detail))
        }
        let uniqueHands = Dictionary(hands.map { ($0.uid, $0) }, uniquingKeysWith: { a, b in
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
            if (a.removedAt != nil) != (b.removedAt != nil) { return a.removedAt != nil ? a : b }
            return (a.candidateUID, a.entriesJSON) <= (b.candidateUID, b.entriesJSON) ? a : b
        }).values
        result.hands = uniqueHands.filter { $0.removedAt == nil }.map { h in
            let entries = try? JSONDecoder().decode([Prayers.HandEntry].self, from: Foundation.Data(h.entriesJSON.utf8))
            return HandSnapshot(id: h.uid, candidate: h.candidateUID, day: h.on, source: h.source, entries: entries ?? [], problem: entries == nil ? "This saved selection is unreadable. Its original has been kept." : nil)
        }.sorted { ($0.day, $0.candidate, $0.id) > ($1.day, $1.candidate, $1.id) }
        let projection = try PrayerMergeProjection(actions)
        for uid in Set(revisions.map(\.prayerUID) + updates.map(\.prayerUID) + events.compactMap(\.prayerUID) + Array(projection.redirects.keys) + Array(projection.redirects.values)) {
            let canon = try projection.canonical(uid)
            result.mergedUIDs[canon, default: []].insert(uid)
            result.canonicalByUID[uid] = canon
        }
        for event in events where event.isLive {
            if let uid = event.prayerUID {
                result.liveEventDaysByCanonical[result.canonicalUID(for: uid), default: []].insert(event.on)
            }
        }
        result.removed = actions.prayers(includeRemoved: true).filter(\.isRemoved)
        return result
    }
    @MainActor static func forecast(_ actions: StudyActions, items: [PrayerItem], events: [Prayers.Event], day: PrayerDealer.Day, settings: Prayers.Settings) throws -> [String] {
        try actions.prayerSelectionEntries(day: day, settings: settings, items: items, events: events).compactMap(\.prayerUID)
    }
    struct PrayerEvidenceIndex {
        private var days: [String: [String]] = [:]
        init(_ events: [Prayers.Event]) {
            var unique: [String: Set<String>] = [:]
            for event in events where event.isLive {
                if let uid = event.prayerUID { unique[uid, default: []].insert(event.on) }
            }
            days = unique.mapValues { $0.sorted() }
        }
        func lastPrayed(_ uid: String, before day: String) -> String? {
            let values = days[uid, default: []]
            var low = 0, high = values.count
            while low < high {
                let middle = (low + high) / 2
                if values[middle] < day { low = middle + 1 } else { high = middle }
            }
            return low > 0 ? values[low - 1] : nil
        }
    }
    struct ForecastEntry: Identifiable, Equatable {
        var id: String
        var heading: String
        var metadata: String
    }
    struct ForecastDay: Identifiable, Equatable {
        var id: String
        var entries: [ForecastEntry]
        var overflow: Bool
        var hasConflicts: Bool
    }
    /// Use the dealer's read-only input pipeline for every day, including rest deadlines,
    /// schedules, merged evidence and person cards. Never simulate future prayer evidence.
    @MainActor static func weekForecast(_ actions: StudyActions, items: [PrayerItem], events: [Prayers.Event], heads: [String: [String]],
                                       startingOn: String, settings: Prayers.Settings) throws -> [ForecastDay] {
        try actions.checkPrayerReads()
        let byUID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return try (0..<7).compactMap { offset in
            guard let key = nextDay(startingOn, offset: offset, zone: settings.timeZoneID),
                  let date = date(key, zone: settings.timeZoneID),
                  let day = PrayerDealer.day(for: date, timeZoneID: settings.timeZoneID) else { return nil }
            let entries = try actions.prayerSelectionEntries(day: day, settings: settings, items: items, events: events)
            return ForecastDay(id: key, entries: entries.compactMap { entry in
                guard let uid = entry.prayerUID else { return nil }
                if let item = byUID[uid] { return ForecastEntry(id: uid, heading: heading(item), metadata: metadata(item)) }
                return ForecastEntry(id: uid, heading: entry.title, metadata: "Person prayer card · In daily rotation")
            }, overflow: entries.count > settings.quota, hasConflicts: entries.contains { heads[$0.prayerUID ?? "", default: []].count > 1 })
        }
    }
    struct AnsweredSections {
        var anniversaries: [PrayerItem]
        var dated: [PrayerItem]
        var undated: [PrayerItem]
        var isEmpty: Bool { anniversaries.isEmpty && dated.isEmpty && undated.isEmpty }
    }
    @MainActor static func answeredSections(_ items: [PrayerItem], on day: String) -> AnsweredSections {
        let wall = items.filter { $0.isAnswered && !$0.isRemoved }
        let anniversaries = Prayers.onThisDay(wall, day: day)
        let anniversaryIDs = Set(anniversaries.map(\.id))
        func hasExactDay(_ item: PrayerItem) -> Bool {
            item.prayerAnsweredOn.map { (try? StudyActions.checkPrayerDay($0)) != nil } ?? false
        }
        func chronology(_ a: PrayerItem, _ b: PrayerItem) -> Bool {
            let aDay = a.prayerAnsweredOn ?? "", bDay = b.prayerAnsweredOn ?? ""
            if aDay != bDay { return aDay > bDay }
            return a.id < b.id
        }
        return AnsweredSections(anniversaries: anniversaries.sorted(by: chronology),
                                dated: wall.filter { hasExactDay($0) && !anniversaryIDs.contains($0.id) }.sorted(by: chronology),
                                undated: wall.filter { !hasExactDay($0) }.sorted { $0.id < $1.id })
    }
    struct RetentionAge {
        var date: Date
        var originalDay: String?
        var label: String { originalDay.map { "Original request day: " + $0 } ?? "Original request day unknown; using saved creation date: " + date.formatted(date: .abbreviated, time: .omitted) }
    }
    static func retentionAge(_ item: PrayerItem, zone: String) -> RetentionAge {
        if let key = item.details?.createdOn, let original = date(key, zone: zone) { return .init(date: original, originalDay: key) }
        return .init(date: item.since, originalDay: nil)
    }
    static func isOlder(_ age: RetentionAge, thanMonths months: Int, now: Date, zone: String) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .current
        guard let cutoff = calendar.date(byAdding: .month, value: -months, to: now) else { return false }
        return age.date < cutoff
    }
    struct PasteRow: Identifiable, Equatable, Codable {
        var id = UUID().uuidString.lowercased()
        var title: String
        var body: String
        var subjectKind = ""
        var name = ""
        var personUID: String?
        var saved = false
    }
    static func paste(_ text: String) -> [PasteRow] {
        text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { line in
            // Only an explicit separator is parsed; names are never inferred from prose.
            let parts = line.components(separatedBy: " :: ")
            return PasteRow(title: String(parts[0].prefix(Questions.labelLimit)), body: parts.count > 1 ? parts.dropFirst().joined(separator: " :: ") : line)
        }
    }
}

extension PrayerUI {
    /// Untouched metadata follows newer saved values. Concurrent edits to the same field require review.
    static func mergeMetadata(original: Prayers.Request, draft: Prayers.Request, current: Prayers.Request) throws -> Prayers.Request {
        var value = draft
        if draft.body == original.body { value.body = current.body }
        func merge<T: Equatable>(_ key: WritableKeyPath<Prayers.Request, T>, _ name: String) throws {
            let old = original[keyPath: key], edited = draft[keyPath: key], saved = current[keyPath: key]
            if edited == old { value[keyPath: key] = saved }
            else if saved != old && saved != edited { throw StudyActions.Problem.message("The saved \(name) changed while you were writing. Your draft is kept; reopen and compare before saving.") }
        }
        try merge(\.title, "title"); try merge(\.category, "category"); try merge(\.priority, "priority")
        // Subject and pin are coherent groups, never a name from one choice with another UID.
        if (draft.subjectKind, draft.personUID, draft.personName) == (original.subjectKind, original.personUID, original.personName) {
            value.subjectKind = current.subjectKind; value.personUID = current.personUID; value.personName = current.personName
        } else if (current.subjectKind, current.personUID, current.personName) != (original.subjectKind, original.personUID, original.personName),
                  (current.subjectKind, current.personUID, current.personName) != (draft.subjectKind, draft.personUID, draft.personName) {
            throw StudyActions.Problem.message("The saved person changed. Your draft is kept; compare the person before saving.")
        }
        if (draft.prayOnKind, draft.prayOnValue) == (original.prayOnKind, original.prayOnValue) {
            value.prayOnKind = current.prayOnKind; value.prayOnValue = current.prayOnValue
        } else if (current.prayOnKind, current.prayOnValue) != (original.prayOnKind, original.prayOnValue),
                  (current.prayOnKind, current.prayOnValue) != (draft.prayOnKind, draft.prayOnValue) {
            throw StudyActions.Problem.message("The saved pin changed. Your draft is kept; compare the pin before saving.")
        }
        if (draft.requestedByUID, draft.requestedByName) == (original.requestedByUID, original.requestedByName) {
            value.requestedByUID = current.requestedByUID; value.requestedByName = current.requestedByName
        } else if (current.requestedByUID, current.requestedByName) != (original.requestedByUID, original.requestedByName),
                  (current.requestedByUID, current.requestedByName) != (draft.requestedByUID, draft.requestedByName) {
            throw StudyActions.Problem.message("The saved requester changed. Your draft is kept; compare before saving.")
        }
        try merge(\.topicName, "topic")
        try merge(\.dailyEnabled, "daily rotation"); try merge(\.createdOn, "creation day")
        try merge(\.dealKey, "rotation key"); try merge(\.isMonument, "monument setting")
        return value
    }
}

extension PrayerUI {
    struct Group: Identifiable {
        var id: String
        var title: String
        var items: [PrayerItem]
    }
    /// Same names with distinct opaque IDs remain separate. Group order follows the selected sort.
    static func groups(_ items: [PrayerItem]) -> [Group] {
        var result: [Group] = []
        var positions: [String: Int] = [:]
        for item in items {
            let d = item.details
            let key = d?.subjectKind == "person" ? "person/" + (d?.personUID ?? "name/" + Questions.fold(d?.personName ?? "")) : (d?.subjectKind == "self" ? "self" : "topics")
            if let index = positions[key] { result[index].items.append(item) }
            else { positions[key] = result.count; result.append(Group(id: key, title: key == "topics" ? "Topics" : Prayers.subject(item), items: [item])) }
        }
        return result
    }
}

extension PrayerUI {
    static func nextSelection(_ ids: [String], current: String, offset: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        let index = ids.firstIndex(of: current) ?? (offset > 0 ? -1 : ids.count)
        return ids[min(max(index + offset, 0), ids.count - 1)]
    }
    static func mergeSettings(original: Prayers.Settings, draft: Prayers.Settings, current: Prayers.Settings) throws -> Prayers.Settings {
        var result = current
        func merge<T: Equatable>(_ key: WritableKeyPath<Prayers.Settings, T>, _ title: String) throws {
            let old = original[keyPath: key], value = draft[keyPath: key], saved = current[keyPath: key]
            if value == old { return }
            guard saved == old || saved == value else { throw StudyActions.Problem.message("The shared \(title) changed while these settings were open. Review it before saving.") }
            result[keyPath: key] = value
        }
        try merge(\.timeZoneID, "prayer time zone"); try merge(\.quota, "selection size"); try merge(\.perCategory, "category allowance")
        return result
    }
}

extension PrayerUI {
    /// Shorthand requires an explicit subject token. A bare name never becomes an identity.
    static func quickCapture(_ text: String) -> Prayers.Request? {
        let parts = text.components(separatedBy: " :: ")
        guard parts.count >= 3 else { return nil }
        let subject = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        var request = Prayers.Request(title: parts[1], body: parts.dropFirst(2).joined(separator: " :: "))
        if subject.hasPrefix("@"), let name = PrayerRoute.name(String(subject.dropFirst())) { request.subjectKind = "person"; request.personName = name }
        else if subject.lowercased() == "myself" { request.subjectKind = "self" }
        else if subject.lowercased() == "topic" { request.subjectKind = "topic" }
        else { return nil }
        return request
    }
}

extension PrayerUI {
    struct AnswerVersion: Equatable, Codable {
        var episodeUID: String?
        var baseUID: String?
        var answer: PrayerSchema.Answer
        var answered: Bool
    }
}

extension StudyActions {
    /// The writing sheet observes the same episode/head that request presentation displays.
    func prayerUIAnswerVersion(_ uid: String) throws -> PrayerUI.AnswerVersion {
        guard let item = prayer(uid), !item.isRemoved else { throw Problem.message("This prayer is no longer here") }
        let episodes = try prayerAnswerEpisodes(uid)
        let chosen = try prayerState(uid)?.answerEpisodeUID.flatMap { id in episodes.first { $0.uid == id } } ?? episodes.first
        let heads = try chosen.map { try prayerVersionHeads(PrayerAnswerRevision.self, targetUID: $0.uid) } ?? []
        guard heads.count <= 1 else { throw Problem.message("Compare this answer’s saved versions before editing it") }
        return .init(episodeUID: chosen?.uid, baseUID: heads.first?.uid ?? chosen?.uid,
                     answer: .init(prayerUID: uid, on: item.prayerAnsweredOn, text: item.answer, noteUID: item.answerNoteUID), answered: item.isAnswered)
    }

    /// Preserve a legacy episode on its first correction, and reject a changed observed head.
    func editPrayerUIAnswer(_ uid: String, from observed: PrayerUI.AnswerVersion, on: String?, text: String) throws {
        try requireHistoryNow()

        try prayerTransaction {
            guard try prayerUIAnswerVersion(uid) == observed, let item = prayer(uid), observed.answered else {
                throw Problem.message("The saved answer changed. Your draft is kept; reopen and compare before saving.")
            }
            let flag = try materializePrayer(item)
            let episode = try observed.episodeUID ?? preservePrayerAnswer(flag)?.uid
            if let episode {
                _ = try editPrayerAnswer(episodeUID: episode, on: on, text: text, noteUID: observed.answer.noteUID,
                                         from: observed.baseUID ?? episode)
            } else {
                try answer(item, text: text, on: .some(on), at: nil)
            }
        }
    }
}
