import Foundation
import CoreGraphics
import SwiftData

/// One identity for prayers written in a note, marked on ink, or made as a standalone request.
/// A promoted prayer keeps its flag and history when its source words or note are no longer here.
struct PrayerItem: Identifiable {
    enum Kind: String { case typed, ink, request }
    var id: String
    var kind: Kind
    var note: Note?
    var text: String
    var flag: QuestionFlag?
    var details: Prayers.Details?
    var answeredLine = false
    var drawingUID: String?
    var drawingIndex: Int?
    var region: CGRect?
    var outline: [Double] = []
    var place: Int = 0
    var since: Date
    var sourceChanged = false
    var historyState: String?
    var historyAnswer: PrayerSchema.Answer?
    var historyConflicts: [String] = []

    var title: String { text.isEmpty ? QuestionPurpose.prayer.unlabelled : text }
    var answer: String { historyAnswer?.text ?? flag?.answer ?? "" }
    var answerNoteUID: String? { historyAnswer?.noteUID ?? flag?.answerNoteUID }
    var answeredAt: Date? { flag?.answeredAt }
    var prayerAnsweredOn: String? {
        if let historyState { return historyState == "answered" ? historyAnswer?.on : nil }
        return flag?.prayerAnsweredOn
    }
    var isAnswered: Bool { historyState.map { $0 == "answered" } ?? Prayers.isAnswered(flag, answeredLine: answeredLine) }
    var isResting: Bool { !isAnswered && (historyState ?? flag?.prayerState) == "resting" }
    var isRemoved: Bool { flag?.removedAt != nil || details?.removedAt != nil }
    var answeredOn: Date? { prayerAnsweredOn.flatMap(PrayerDealer.date) ?? answeredAt ?? (answeredLine && (flag?.prayerState ?? "").isEmpty ? since : nil) }

    init(_ item: QuestionItem, details: Prayers.Details? = nil) {
        id = item.id
        kind = item.kind == .ink ? .ink : .typed
        note = item.note
        text = item.text
        flag = item.flag
        self.details = details
        answeredLine = item.answeredLine
        drawingUID = item.drawingUID
        drawingIndex = item.drawingIndex
        region = item.region
        outline = item.outline
        place = item.place
        since = item.since
        sourceChanged = item.sourceChanged
    }

    init(flag: QuestionFlag, note: Note? = nil, details: Prayers.Details? = nil, sourceChanged: Bool = false) {
        id = flag.uid
        kind = Kind(rawValue: flag.kind) ?? .ink
        self.note = note
        text = flag.wordLabel
        self.flag = flag
        self.details = details
        since = flag.createdAt
        self.sourceChanged = sourceChanged
        if kind == .ink { drawingUID = flag.drawingUID; region = flag.region; outline = flag.loop }
    }

    /// A changed typed source in a live note retains a row for its explicit relink choices.
    /// Standalone/detached requests need no pretend Note or Scripture anchor for old screens.
    var questionItem: QuestionItem? {
        guard let note, kind != .request, kind == .typed || !sourceChanged else { return nil }
        return QuestionItem(id: id, kind: kind == .ink ? .ink : .typed, purpose: .prayer, note: note, text: text,
                            flag: flag, answeredLine: answeredLine, drawingUID: drawingUID, drawingIndex: drawingIndex,
                            region: region, outline: outline, place: place, since: since, sourceChanged: sourceChanged)
    }
}

enum Prayers {
    static let bodyLimit = 100_000
    static let states = ["", "active", "resting", "answered", "situation-changed", "no-longer-current"]
    static let categories = ["family", "church", "world", "personal"]
    static let priorities = ["high", "normal", "low"]
    static let subjects = ["person", "self", "topic"]
    static let detailFields = ["rank", "subjectKind", "personUID", "personName", "body", "category", "priority",
                               "prayOnKind", "prayOnValue", "createdOn", "dealKey", "isMonument", "dailyEnabled", "removedAt", "requestedByUID", "requestedByName", "topicName", "thanksgivingSourceUID"]
    static let settingsFields = ["rank", "timeZoneID", "quota", "perCategory", "removedAt", "setupConfirmed", "firstDealConfirmed", "setupManifestJSON"]

    static func isAnswered(_ flag: QuestionFlag?, answeredLine: Bool = false) -> Bool {
        flag?.prayerState == "answered" || flag?.answeredAt != nil
            || ((flag?.prayerState ?? "").isEmpty && answeredLine)
    }

    /// Value snapshots, never unsaved SwiftData models: resolving duplicates must not mutate a
    /// context or depend on later cleanup. Field clocks use updatedAt for older unclocked rows.
    struct Details: Equatable {
        var uid: String
        var rank: Double
        var subjectKind: String
        var personUID: String?
        var personName: String
        var body: String
        var category: String
        var priority: String
        var prayOnKind: String
        var prayOnValue: String
        var createdOn: String?
        var dealKey: String
        var isMonument: Bool
        var dailyEnabled: Bool
        var createdAt: Date
        var updatedAt: Date
        var removedAt: Date?
        var fieldUpdatedAtJSON: String
        var requestedByUID: String?
        var requestedByName = ""
        var topicName = ""
        var thanksgivingSourceUID: String?
        var associationJSON = ""
        var scheduleJSON = ""
        var requesterJSON = ""
        var associationConflicts: [String] = []
        var scheduleConflicts: [String] = []
    }

    struct Settings: Equatable {
        var uid = "prayer-settings"
        var rank: Double = 0
        var timeZoneID = "UTC"
        var setupManifestJSON = ""
        var setupConfirmed = false
        var firstDealConfirmed = false
        var quota = 5
        var perCategory = 1
        var createdAt: Date = .distantPast
        var updatedAt: Date = .distantPast
        var removedAt: Date?
        var fieldUpdatedAtJSON = "{}"
    }

    struct Event: Identifiable, Equatable {
        var id: String
        var rank: Double
        var prayerUID: String?
        var personUID: String?
        var on: String
        var evidence: String
        var createdAt: Date
        var updatedAt: Date
        var removedAt: Date?
        var isLive: Bool { removedAt == nil }
    }

    static func clocks(_ json: String) -> [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: Data(json.utf8))) ?? [:]
    }

    static func clockJSON(_ clocks: [String: Double]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(data: (try? encoder.encode(clocks)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
    }

    /// Preserve clocks for untouched fields before advancing the record's updatedAt.
    static func touching(_ json: String, fields: [String], all: [String], previous: Date, at: Date) -> String {
        var stamps = clocks(json)
        for field in all where stamps[field] == nil { stamps[field] = previous.timeIntervalSince1970 }
        for field in fields { stamps[field] = at.timeIntervalSince1970 }
        return clockJSON(stamps)
    }

    /// A deterministic tie-breaker for equal timestamps (no reliance on fetch/input order).
    private static func tie<T>(_ value: T) -> String { String(reflecting: value) }

    @MainActor
    static func details(_ rows: [PrayerDetails]) -> [String: Details] {
        Dictionary(grouping: rows, by: \.uid).mapValues { copies in
            let parsed = Dictionary(uniqueKeysWithValues: copies.map { (ObjectIdentifier($0), clocks($0.fieldUpdatedAtJSON)) })
            func stamp(_ row: PrayerDetails, _ fields: [String]) -> Double {
                let c = parsed[ObjectIdentifier(row)] ?? [:]
                if fields.contains("association"), let group = try? PrayerSchema.decode(AssociationValue.self, row.associationJSON) { return group.clock }
                if fields.contains("schedule"), let group = try? PrayerSchema.decode(ScheduleValue.self, row.scheduleJSON) { return group.clock }
                if fields.contains("requester"), let group = try? PrayerSchema.decode(RequesterValue.self, row.requesterJSON) { return group.clock }
                return fields.compactMap { c[$0] }.max() ?? row.updatedAt.timeIntervalSince1970
            }
            func group(_ fields: [String], _ value: (PrayerDetails) -> String) -> PrayerDetails {
                copies.max { a, b in
                    let x = stamp(a, fields), y = stamp(b, fields)
                    return x == y ? value(a) < value(b) : x < y
                }!
            }
            let association = group(["association", "subjectKind", "personUID", "personName"]) { String(reflecting: associationValue($0)) }
            let schedule = group(["schedule", "prayOnKind", "prayOnValue"]) { String(reflecting: scheduleValue($0)) }
            let requester = group(["requester", "requestedByUID", "requestedByName"]) { String(reflecting: requesterValue($0)) }
            func pick<T>(_ field: String, _ key: KeyPath<PrayerDetails, T>) -> (T, Double) {
                let row = copies.max {
                    let a = parsed[ObjectIdentifier($0)]?[field] ?? $0.updatedAt.timeIntervalSince1970
                    let b = parsed[ObjectIdentifier($1)]?[field] ?? $1.updatedAt.timeIntervalSince1970
                    return a == b ? tie($0[keyPath: key]) < tie($1[keyPath: key]) : a < b
                }!
                return (row[keyPath: key], parsed[ObjectIdentifier(row)]?[field] ?? row.updatedAt.timeIntervalSince1970)
            }
            var stamps: [String: Double] = [:]
            func value<T>(_ field: String, _ key: KeyPath<PrayerDetails, T>) -> T {
                let (value, stamp) = pick(field, key); stamps[field] = stamp; return value
            }
            let result = Details(uid: copies[0].uid, rank: value("rank", \.rank), subjectKind: associationValue(association).subjectKind,
                                 personUID: associationValue(association).personUID, personName: associationValue(association).personName,
                                 body: value("body", \.body), category: value("category", \.category), priority: value("priority", \.priority),
                                 prayOnKind: scheduleValue(schedule).kind, prayOnValue: scheduleValue(schedule).value,
                                 createdOn: value("createdOn", \.createdOn), dealKey: value("dealKey", \.dealKey),
                                 isMonument: value("isMonument", \.isMonument), dailyEnabled: value("dailyEnabled", \.dailyEnabled),
                                 createdAt: copies.map(\.createdAt).min()!, updatedAt: copies.map(\.updatedAt).max()!,
                                 removedAt: value("removedAt", \.removedAt), fieldUpdatedAtJSON: "{}")
            var resolved = result
            for field in ["association", "subjectKind", "personUID", "personName"] { stamps[field] = stamp(association, ["association", "subjectKind", "personUID", "personName"]) }
            for field in ["schedule", "prayOnKind", "prayOnValue"] { stamps[field] = stamp(schedule, ["schedule", "prayOnKind", "prayOnValue"]) }
            resolved.requestedByUID = requesterValue(requester).personUID; resolved.requestedByName = requesterValue(requester).name
            resolved.associationJSON = association.associationJSON; resolved.scheduleJSON = schedule.scheduleJSON; resolved.requesterJSON = requester.requesterJSON
            resolved.topicName = value("topicName", \.topicName); resolved.thanksgivingSourceUID = value("thanksgivingSourceUID", \.thanksgivingSourceUID)
            resolved.associationConflicts = Array(Set(copies.map { row in let v = associationValue(row); return "\(v.subjectKind)/\(v.personUID ?? "")/\(v.personName)" })).sorted()
            resolved.scheduleConflicts = Array(Set(copies.map { row in let v = scheduleValue(row); return "\(v.kind)/\(v.value)" })).sorted()
            resolved.fieldUpdatedAtJSON = clockJSON(stamps)
            return resolved
        }
    }

    @MainActor
    static func settings(_ rows: [PrayerSettings]) -> Settings {
        let copies = rows.filter { $0.uid == PrayerSettings.singletonUID }
        guard !copies.isEmpty else { return Settings() }
        var stamps: [String: Double] = [:]
        func value<T>(_ field: String, _ key: KeyPath<PrayerSettings, T>) -> T {
            let row = copies.max {
                let a = clocks($0.fieldUpdatedAtJSON)[field] ?? $0.updatedAt.timeIntervalSince1970
                let b = clocks($1.fieldUpdatedAtJSON)[field] ?? $1.updatedAt.timeIntervalSince1970
                return a == b ? tie($0[keyPath: key]) < tie($1[keyPath: key]) : a < b
            }!
            stamps[field] = clocks(row.fieldUpdatedAtJSON)[field] ?? row.updatedAt.timeIntervalSince1970
            return row[keyPath: key]
        }
        var result = Settings(rank: value("rank", \.rank), timeZoneID: value("timeZoneID", \.timeZoneID), quota: value("quota", \.quota),
                              perCategory: value("perCategory", \.perCategory), createdAt: copies.map(\.createdAt).min()!,
                              updatedAt: copies.map(\.updatedAt).max()!, removedAt: value("removedAt", \.removedAt))
        result.setupManifestJSON = value("setupManifestJSON", \.setupManifestJSON)
        result.setupConfirmed = value("setupConfirmed", \.setupConfirmed)
        result.firstDealConfirmed = value("firstDealConfirmed", \.firstDealConfirmed)
        result.fieldUpdatedAtJSON = clockJSON(stamps)
        return result
    }

    @MainActor
    static func events(_ rows: [PrayerEvent]) -> [Event] {
        // Group by target and day, not physical uid. Older imports may use another uid.
        let valid = rows.filter { !($0.prayerUID ?? $0.personUID ?? "").isEmpty }
        return Dictionary(grouping: valid, by: { ($0.prayerUID == nil ? "person/" : "prayer/") + ($0.prayerUID ?? $0.personUID ?? "") + "/" + $0.on })
            .values.map { copies in
                let row = copies.max {
                    if $0.updatedAt != $1.updatedAt { return $0.updatedAt < $1.updatedAt }
                    if ($0.removedAt != nil) != ($1.removedAt != nil) { return $0.removedAt == nil }
                    return ($0.rank, $0.uid) < ($1.rank, $1.uid)
                }!
                return Event(id: "prayed/\(row.prayerUID ?? ("person/" + (row.personUID ?? "")))/\(row.on)", rank: row.rank, prayerUID: row.prayerUID,
                             personUID: row.prayerUID == nil ? row.personUID : nil, on: row.on,
                             evidence: copies.contains { $0.evidence == "tapped" } ? "tapped" : "imported",
                             createdAt: copies.map(\.createdAt).min()!, updatedAt: copies.map(\.updatedAt).max()!,
                             removedAt: copies.contains { $0.removedAt == nil } ? nil : copies.compactMap(\.removedAt).max())
            }.sorted { ($0.on, $0.id, $0.personUID ?? "") < ($1.on, $1.id, $1.personUID ?? "") }
    }
}

extension StudyActions {
    func prayerDetails(_ uid: String) -> Prayers.Details? {
        guard var details = Prayers.details(fetch(PrayerDetails.self, #Predicate { $0.uid == uid }))[uid] else { return nil }
        if let head = prayerHeads(uid).first { details.body = head.body }
        return details
    }

    func prayerSettings() -> Prayers.Settings { Prayers.settings(fetch(PrayerSettings.self)) }
    func prayerEvents(on day: String? = nil, includeRemoved: Bool = false) -> [Prayers.Event] {
        let events: [Prayers.Event]
        do { events = try resolvedPrayerEvents(on: day) }
        catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error; return [] }
        return events.filter { includeRemoved || $0.isLive }
    }

    /// Note-backed prayers keep precisely their existing order. The unscoped list also retains
    /// promoted sources that changed/disappeared and standalone requests, with the same uid.
    func prayers(in notes: [Note]? = nil, answered: Bool? = nil, includeRemoved: Bool = false) -> [PrayerItem] {
        var details = Prayers.details(fetch(PrayerDetails.self))
        for (uid, revisions) in Dictionary(grouping: fetch(PrayerRevision.self), by: \.prayerUID) {
            if let head = Self.prayerHeads(among: revisions).first { details[uid]?.body = head.body }
        }
        let flags = Questions.resolvedFlags(fetch(QuestionFlag.self))
        let sourceNotes = notes ?? fetch(Note.self, #Predicate { $0.deletedAt == nil })
        let byNote = Dictionary(sourceNotes.filter { $0.deletedAt == nil }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let words: [String: (body: String, written: Date, heads: Int)]
        if let notes, notes.count <= 8 {
            words = Dictionary(notes.compactMap { note in
                current(note).map { (note.uid, (body: $0.body, written: $0.createdAt, heads: 1)) }
            }, uniquingKeysWith: { a, _ in a })
        } else { words = currentWords() }
        var result = questions(in: sourceNotes, purpose: .prayer, flags: flags, words: words).map { PrayerItem($0, details: details[$0.id]) }
        var seen = Set(result.map(\.id))
        let noteUIDs = notes.map { Set($0.filter { $0.deletedAt == nil }.map(\.uid)) }
        for flag in flags where flag.purposeKind == .prayer && (flag.kind == "request" || details[flag.uid] != nil || (includeRemoved && flag.removedAt != nil)) {
            if noteUIDs == nil || (flag.kind == "typed" && noteUIDs?.contains(flag.noteUID) == true) {
                if seen.insert(flag.uid).inserted {
                    var item = prayerFromFlag(flag, details: details[flag.uid], source: byNote[flag.noteUID], sourceBody: words[flag.noteUID]?.body ?? "")
                    if item.sourceChanged { item.place = Int.max }
                    result.append(item)
                }
            }
        }
        let states = Dictionary(grouping: fetch(PrayerStateChange.self), by: \.targetUID)
        let episodes = Dictionary(grouping: fetch(PrayerAnswerEpisode.self), by: \.targetUID)
        let answers = Dictionary(grouping: fetch(PrayerAnswerRevision.self), by: \.targetUID)
        result = result.map { projectPrayerHistory($0, states: states[$0.id] ?? [], episodes: episodes[$0.id] ?? [], answers: answers) }
        return result.filter { (includeRemoved || !$0.isRemoved) && (answered == nil || $0.isAnswered == answered) }
    }

    func prayers(of note: Note, answered: Bool? = nil) -> [PrayerItem] {
        prayers(in: [note], answered: answered).sorted {
            ($0.place, $0.region?.minY ?? 0, $0.region?.minX ?? 0) < ($1.place, $1.region?.minY ?? 0, $1.region?.minX ?? 0)
        }
    }

    func prayers(of sermon: SermonSession, answered: Bool? = nil) -> [PrayerItem] {
        items(in: sermon).flatMap { prayers(of: $0.note, answered: answered) }
    }

    func allPrayers() -> [PrayerItem] {
        let all = prayers()
        return all.filter { !$0.isAnswered }.sorted { ($0.since, $0.id) > ($1.since, $1.id) }
            + all.filter(\.isAnswered).sorted { ($0.answeredOn ?? .distantPast, $0.id) > ($1.answeredOn ?? .distantPast, $1.id) }
    }

    func prayer(_ id: String, includeRemoved: Bool = false) -> PrayerItem? {
        if let q = question(id), q.purpose == .prayer {
            let item = PrayerItem(q, details: prayerDetails(id))
            return includeRemoved || !item.isRemoved ? prayerWithHistory(item) : nil
        }
        guard let flag = questionFlag(id), flag.purposeKind == .prayer,
              flag.kind == "request" || prayerDetails(id) != nil || (includeRemoved && flag.removedAt != nil) else { return nil }
        let item = prayerFromFlag(flag, details: prayerDetails(id))
        return includeRemoved || !item.isRemoved ? prayerWithHistory(item) : nil
    }

    func prayerUpdates(_ uid: String, includeRemoved: Bool = false) -> [PrayerUpdate] {
        let rows = fetch(PrayerUpdate.self, #Predicate { $0.prayerUID == uid })
        return Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
            .values.filter { includeRemoved || $0.removedAt == nil }
            .sorted { ($0.on, $0.createdAt, $0.uid) < ($1.on, $1.createdAt, $1.uid) }
    }

    private func prayerFromFlag(_ flag: QuestionFlag, details: Prayers.Details?) -> PrayerItem {
        let source = note(flag.noteUID).flatMap { $0.deletedAt == nil ? $0 : nil }
        return prayerFromFlag(flag, details: details, source: source, sourceBody: source.map(body) ?? "")
    }

    private func prayerFromFlag(_ flag: QuestionFlag, details: Prayers.Details?, source: Note?, sourceBody: String) -> PrayerItem {
        var matches = flag.kind == "request"
        if source != nil {
            let body = sourceBody
            if flag.kind == "typed" {
                matches = body.split(separator: "\n").compactMap(Questions.typedLine).contains {
                    $0.purpose == .prayer && Questions.fold($0.text) == Questions.fold(flag.label)
                }
            } else if flag.kind == "ink" { matches = DrawingFormat.references(in: body).contains(flag.drawingUID) }
        }
        return PrayerItem(flag: flag, note: source, details: details, sourceChanged: !matches)
    }

    /// The existing mixed note list takes its prayer rows through the same adapter as Today.
    func questionsAndPrayers(of note: Note) -> [QuestionItem] {
        let other = questions(of: note).filter { $0.purpose != .prayer }
        return (other + prayers(of: note).compactMap(\.questionItem)).sorted {
            ($0.place, $0.region?.minY ?? 0, $0.region?.minX ?? 0) < ($1.place, $1.region?.minY ?? 0, $1.region?.minX ?? 0)
        }
    }
}
