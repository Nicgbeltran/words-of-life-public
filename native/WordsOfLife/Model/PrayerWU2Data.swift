import Foundation

/// Value-only adapters for the schema lane's append-only actions. No view fetches a graph.
enum PrayerWU2 {
    struct ScheduleEditor {
        var value = PrayerSchema.Schedule()
        var every = false
        var count = 7
        var hasStart = false
        var hasEnd = false
        var daily = false
        var first = ""
        var last = ""
        var from = ""
        var through = ""
        mutating func choose(_ p: PrayerSchema.Schedule) {
            value = p; every = p.everyDays != nil; count = p.everyDays ?? 7
            hasStart = p.startsOn != nil; hasEnd = p.endsOn != nil; daily = p.dailyFrom != nil
            first = p.startsOn ?? first; last = p.endsOn ?? last
            from = p.dailyFrom ?? from; through = p.dailyThrough ?? through
        }
        var payload: PrayerSchema.Schedule {
            var p = value; p.everyDays = every ? count : nil
            p.startsOn = every || hasStart ? first : nil; p.endsOn = hasEnd ? last : nil
            p.dailyFrom = daily ? from : nil; p.dailyThrough = daily ? through : nil
            return p
        }
    }
    struct Version<Value: Equatable>: Identifiable, Equatable {
        var id: String
        var value: Value
    }
    struct NamedChoice: Identifiable {
        var id: String
        var heads: [Version<PrayerSchema.NamedView>]
    }
    struct PersonChoice: Identifiable {
        var id: String
        var heads: [Version<PrayerSchema.PersonCard>]
    }
    struct DraftChoice: Identifiable {
        var id: String
        var heads: [Version<PrayerSchema.WritingDraft>]
    }
    private struct GroupChoice: Codable { var people: Bool; var nameOnlyPerson: String? }
    static func definition(_ filter: PrayerUI.Filter, grouped: Bool) throws -> [String: String] {
        var value = ["query": filter.search, "status": filter.status, "category": filter.category,
                     "priority": filter.priority, "schedule": filter.schedule, "source": filter.source,
                     "sort": filter.sort.rawValue]
        // Named-only subjects are view choices, not guessed People identities.
        let nameOnly = filter.person.hasPrefix("name/") ? filter.person : nil
        if filter.person != "all", nameOnly == nil { value["personUID"] = try PrayerSchema.personUID(filter.person) }
        value["group"] = try PrayerSchema.json(GroupChoice(people: grouped, nameOnlyPerson: nameOnly))
        return value
    }
    static func selection(_ value: PrayerSchema.NamedView) throws -> (PrayerUI.Filter, Bool) {
        let d = value.definition
        var f = PrayerUI.Filter()
        f.search = d["query"] ?? ""; f.status = d["status"] ?? "all"; f.category = d["category"] ?? "all"
        f.priority = d["priority"] ?? "all"; f.person = d["personUID"] ?? "all"
        f.schedule = d["schedule"] ?? "all"; f.source = d["source"] ?? "all"
        guard let sort = PrayerUI.Sort(rawValue: d["sort"] ?? "person"),
              ["all", "active", "resting", "answered", "removed", "situation-changed", "no-longer-current"].contains(f.status),
              (["all"] + Prayers.categories).contains(f.category), (["all"] + Prayers.priorities).contains(f.priority),
              ["all", "none", "weekday", "date", "richer"].contains(f.schedule),
              ["all", "request", "typed", "ink"].contains(f.source) else {
            throw StudyActions.Problem.message("This named view uses choices this version cannot display")
        }
        f.sort = sort
        if let group = d["group"], group.hasPrefix("{") {
            let g = try PrayerSchema.decode(GroupChoice.self, group)
            if let name = g.nameOnlyPerson { guard name.hasPrefix("name/") else { throw CocoaError(.fileReadCorruptFile) }; f.person = name }
            return (f, g.people)
        }
        return (f, d["group"] != "none")
    }
    static func personUID(_ row: Prayers.HandRow) -> String? {
        guard let uid = row.entry.prayerUID, uid.hasPrefix("person-card/") else { return nil }
        return String(uid.dropFirst("person-card/".count))
    }
    static func hasPrayed(_ row: Prayers.HandRow, on day: String, events: [Prayers.Event], merged: [String: Set<String>] = [:]) -> Bool {
        if let person = personUID(row) { return events.contains { $0.isLive && $0.personUID == person && $0.prayerUID == nil && $0.on == day } }
        guard let uid = row.entry.prayerUID else { return false }
        let sources = merged[uid] ?? merged.first(where: { $0.value.contains(uid) })?.value ?? [uid]
        return events.contains { $0.isLive && $0.prayerUID.map(sources.contains) == true && $0.on == day }
    }
    static func sessionRows(original: [Prayers.HandRow], additions: [Prayers.HandRow], on day: String,
                            events: [Prayers.Event], remaining: Bool, limit: Int, merged: [String: Set<String>] = [:]) -> [Prayers.HandRow] {
        var seen = Set<String>()
        return Array((original + additions).filter { row in
            let uid = row.entry.prayerUID ?? row.id
            let key = merged.first(where: { $0.value.contains(uid) })?.key ?? uid
            return seen.insert(key).inserted && (!remaining || !hasPrayed(row, on: day, events: events, merged: merged))
        }.prefix(max(1, limit)))
    }
    static func state(_ item: PrayerItem) -> String {
        let state = item.isRemoved ? "removed" : item.isAnswered ? "answered" : item.isResting ? "resting" : item.historyState ?? item.flag?.prayerState ?? "active"
        return state.isEmpty ? "active" : state
    }
    static func stateLabel(_ state: String) -> String {
        switch state { case "situation-changed": return "Situation changed"; case "no-longer-current": return "No longer current"; default: return state.capitalized }
    }
    static func scheduleSummary(_ s: PrayerSchema.Schedule) -> String {
        let days = ["", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        var parts = s.weekdays.sorted().compactMap { (1...7).contains($0) ? days[$0] : nil }
        if let every = s.everyDays { parts.append("Every \(every) days from " + (s.startsOn ?? "Unknown day")) }
        if let from = s.dailyFrom, let through = s.dailyThrough { parts.append("Daily \(from) through \(through)") }
        if let start = s.startsOn, s.everyDays == nil { parts.append("From " + start) }
        if let end = s.endsOn { parts.append("Through " + end) }
        return parts.isEmpty ? "No extra scheduled days" : parts.joined(separator: " · ")
    }
    static func draftPayload(_ draft: PrayerUIDraft, disposition: String = "pending") throws -> PrayerSchema.WritingDraft {
        try PrayerSyncedDrafts.payload(draft, disposition: disposition)
    }
    static func recoveredDraft(_ row: Version<PrayerSchema.WritingDraft>, target: String) throws -> PrayerUIDraft {
        guard row.value.disposition == "pending" else { throw StudyActions.Problem.message("This draft was already applied or dismissed. Its earlier writing remains in history.") }
        return try PrayerSyncedDrafts.recovered(row.value, target: target, version: row.id)
    }
}

extension StudyActions {
    /// Crash recovery must reconcile durable paste rows before the human can edit them.
    func prayerWU2PasteAlreadySaved(_ row: PrayerUI.PasteRow) throws -> Bool {
        try requireHistoryNow()

        try checkPrayerReads()
        let uid = "request/" + row.id
        guard let item = prayer(uid, includeRemoved: true) else { return false }
        var wanted = Prayers.Request(title: row.title, body: row.body)
        wanted.subjectKind = row.subjectKind; wanted.personName = row.name; wanted.personUID = row.personUID
        wanted = try checkedPrayer(wanted)
        guard !item.isRemoved, item.kind == .request, prayerHeads(uid).count == 1,
              Prayers.request(for: item) == wanted else {
            throw Problem.message("This paste row's ID is already saved with different writing or state. Your recovery is kept. Review the saved request; keep changed words as an independent new request.")
        }
        return true
    }
    func savePrayerWU2PasteRow(_ row: PrayerUI.PasteRow) throws {
        try PrayerReviewWorkflows.savePaste(self, rows: [row])
    }
    func savePrayerWU2Schedule(_ uid: String, value: PrayerSchema.Schedule, from base: String?, observed: [String], resolving: Bool, versionUID: String = UUID().uuidString.lowercased()) throws {
        try requireHistoryNow()

        try prayerTransaction {
            try prayerWU2Check(PrayerSchedule.self, target: uid, observed: observed)
            _ = try setPrayerSchedule(uid, value, from: base, resolving: resolving ? observed : [], uid: versionUID)
        }
    }
    func prayerWU2Heads<T: PrayerVersionRecord, V: Decodable & Equatable>(_ type: T.Type, _ value: V.Type, target: String) throws -> [PrayerWU2.Version<V>] {
        try prayerVersionHeads(type, targetUID: target).map { .init(id: $0.uid, value: try PrayerSchema.decode(value, $0.payloadJSON)) }
    }
    func prayerWU2Views() throws -> [PrayerWU2.NamedChoice] {
        try prayerWU2Groups(PrayerNamedView.self, PrayerSchema.NamedView.self).map { .init(id: $0.0, heads: $0.1) }
    }
    func prayerWU2People() throws -> [PrayerWU2.PersonChoice] {
        try prayerWU2Groups(PrayerPersonCard.self, PrayerSchema.PersonCard.self).map { .init(id: $0.0, heads: $0.1) }
    }
    func prayerWU2Drafts() throws -> [PrayerWU2.DraftChoice] {
        try prayerWU2Groups(PrayerWritingDraft.self, PrayerSchema.WritingDraft.self).map { .init(id: $0.0, heads: $0.1) }
    }
    private func prayerWU2Groups<T: PrayerVersionRecord, V: Decodable & Equatable>(_ type: T.Type, _ value: V.Type) throws -> [(String, [PrayerWU2.Version<V>])] {
        let groups = Dictionary(grouping: try prayerVersions(type), by: \.targetUID)
        return try groups.keys.sorted().map { key in
            (key, try Self.prayerVersionHeads(groups[key] ?? []).map { .init(id: $0.uid, value: try PrayerSchema.decode(value, $0.payloadJSON)) })
        }
    }
    /// Refuse changed metadata graphs rather than silently basing a form on the newest head.
    func prayerWU2Check<T: PrayerVersionRecord>(_ type: T.Type, target: String, observed: [String]) throws {
        guard Set(try prayerVersionHeads(type, targetUID: target).map(\.uid)) == Set(observed) else {
            throw Problem.message("The saved versions changed. Your writing is kept; close and compare the latest versions before saving.")
        }
    }
    func publishPrayerUIDraft(_ draft: PrayerUIDraft) throws -> PrayerUIDraft {
        var result = draft
        _ = try PrayerSyncedDrafts.publish(&result, actions: self)
        return result
    }
    func finishPrayerUIDraft(_ draft: PrayerUIDraft, disposition: String) throws {
        try PrayerSyncedDrafts.finish(draft, actions: self, disposition: disposition)
    }
    func prayerWU2AnswerHeads(_ episode: String) throws -> [PrayerWU2.Version<PrayerSchema.Answer>] {
        let heads = try prayerWU2Heads(PrayerAnswerRevision.self, PrayerSchema.Answer.self, target: episode)
        if !heads.isEmpty { return heads }
        guard let row = try prayerVersions(PrayerAnswerEpisode.self).first(where: { $0.uid == episode }) else { throw Problem.message("This answer episode has not arrived") }
        return [.init(id: row.uid, value: try PrayerSchema.decode(PrayerSchema.Answer.self, row.payloadJSON))]
    }
}

extension PrayerWU2.Version: Codable where Value: Codable {}

extension StudyActions {
    /// A repeat or an already-dealt target does not create duplicate visible cards or evidence.
    func prayerWU2AddSession(_ value: PrayerSchema.Addition) throws {
        try requireHistoryNow()

        try prayerTransaction {
            try checkPrayerReads()
            let hand = prayerHand(on: value.on)
            let target = value.prayerUID ?? value.personUID.map { "person-card/" + $0 }
            guard !(hand?.rows.contains(where: { $0.entry.prayerUID == target }) ?? false) else { return }
            let key = value.on + "/" + (value.prayerUID ?? value.personUID ?? "")
            let heads = try prayerVersionHeads(PrayerSessionAddition.self, targetUID: key)
            guard heads.count <= 1 else { throw Problem.message("Compare conflicting session additions before changing this card") }
            if let head = heads.first, try PrayerSchema.decode(PrayerSchema.Addition.self, head.payloadJSON).removed == false { return }
            _ = try addToPrayerSession(value, from: heads.first?.uid)
        }
    }
}

extension StudyActions {
    /// The applied version is a durable retry receipt even for a never-published local draft.
    /// It commits with the linked card, so a cold interruption cannot create a second card.
    @discardableResult func addPrayerUIThanksgiving(sourceUID: String, request: Prayers.Request, draft: PrayerUIDraft) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            let source = try prayerUIThanksgivingSource(sourceUID, draftUID: draft.id)
            try PrayerSyncedDrafts.checkPending(draft, actions: self)
            let added = try continueInThanksgiving(source, request: request)
            var receipt = draft; receipt.fields["appliedUID"] = added.uid
            _ = try savePrayerDraft(uid: draft.id, PrayerWU2.draftPayload(receipt, disposition: "applied"), from: draft.syncedHeadUID)
            return added
        }
    }
    func prayerUIThanksgivingSource(_ sourceUID: String, draftUID: String) throws -> PrayerItem {
        try requireHistoryNow()

        guard try !prayerVersions(PrayerWritingDraft.self, targetUID: draftUID).contains(where: {
            try PrayerSchema.decode(PrayerSchema.WritingDraft.self, $0.payloadJSON).disposition == "applied"
        }) else { throw Problem.message("This thanksgiving draft was already applied. Open the saved card rather than creating it again.") }
        guard let source = prayer(sourceUID), source.isAnswered, !source.isRemoved else { throw Problem.message("The original answer changed. Keep this draft and review the source before continuing in thanksgiving.") }
        return source
    }
}

extension PrayerWU2 {
    struct AdditionChoice: Identifiable {
        var id: String
        var heads: [Version<PrayerSchema.Addition>]
    }
}
extension StudyActions {
    func prayerWU2Additions(on day: String) throws -> [PrayerWU2.AdditionChoice] {
        let groups = Dictionary(grouping: try prayerVersions(PrayerSessionAddition.self), by: \.targetUID)
        return try groups.keys.sorted().compactMap { key in
            let heads = try Self.prayerVersionHeads(groups[key] ?? []).map {
                PrayerWU2.Version(id: $0.uid, value: try PrayerSchema.decode(PrayerSchema.Addition.self, $0.payloadJSON))
            }
            return heads.contains { $0.value.on == day } ? .init(id: key, heads: heads) : nil
        }
    }
    func resolvePrayerUIAddition(_ choice: PrayerWU2.AdditionChoice, using selected: String, removed: Bool) throws {
        try requireHistoryNow()

        try prayerTransaction {
            try prayerWU2Check(PrayerSessionAddition.self, target: choice.id, observed: choice.heads.map(\.id))
            guard var value = choice.heads.first(where: { $0.id == selected })?.value else { throw Problem.message("Choose a compared session addition") }
            value.removed = removed
            _ = try savePrayerVersion(PrayerSessionAddition.self, targetUID: choice.id, payload: value, from: selected, resolving: choice.heads.map(\.id))
        }
    }
}
