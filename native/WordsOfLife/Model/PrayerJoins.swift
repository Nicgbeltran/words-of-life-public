import Foundation
import SwiftData

/// Text snapshots for the relink picker. Rendering these never asks SwiftData for a sermon.
struct PrayerRelinkCandidate: Identifiable {
    let prayer: PrayerItem
    let title: String
    let heading: String
    var id: String { prayer.id }
}

extension Prayers {
    struct Person: Identifiable, Equatable {
        var uid: String?
        var name: String
        var requestTitle = ""
        var aliases: [String] = []
        var lastUsedAt: Date = .distantPast
        var id: String { uid ?? "name/" + Questions.fold(name) }
        /// Someone this study prays for, not only a name offered from the task tracker's roster.
        var fromRequests: Bool { !requestTitle.isEmpty }
    }

    /// Legacy capture compatibility. New native capture uses capturePrayer(_:passage:library:)
    /// and an independently validated, versioned reference rather than appending to the words.
    static func withPassage(_ body: String, _ passage: PassageRef) -> String {
        body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\nPassage: " + passage.formatted
    }

    static func personNameClock(_ details: Details, requester: Bool = false) -> Double {
        if requester, let value = try? PrayerSchema.decode(RequesterValue.self, details.requesterJSON) { return value.clock }
        if !requester, let value = try? PrayerSchema.decode(AssociationValue.self, details.associationJSON) { return value.clock }
        let values = clocks(details.fieldUpdatedAtJSON)
        let fields = requester ? ["requester", "requestedByUID", "requestedByName"] : ["association", "personName", "personUID", "subjectKind"]
        return fields.compactMap { values[$0] }.max() ?? details.updatedAt.timeIntervalSince1970
    }
    static func newestPersonName(_ a: Details, _ b: Details) -> Bool {
        (personNameClock(a), a.uid) > (personNameClock(b), b.uid)
    }

    static func personChoices(_ people: [Person], query: String) -> [Person] {
        let words = Questions.fold(query).split(separator: " ")
        return people.filter { person in
            let text = Questions.fold(([person.name, person.requestTitle] + person.aliases).joined(separator: " "))
            return words.allSatisfy { text.contains($0) }
        }.sorted {
            if words.isEmpty, $0.lastUsedAt != $1.lastUsedAt { return $0.lastUsedAt > $1.lastUsedAt }
            return ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id)
        }
    }

    /// The picker and shared presentation use the same enriched value snapshots. Reuse the
    /// already-loaded graph instead of rebuilding it or fetching while a picker renders.
    static func people(in items: [PrayerItem], priorNames: [String: [String]],
                       roster: PeopleLink.Roster? = PeopleLink.Current.shared.roster) -> [Person] {
        let candidates = items.flatMap { item -> [(Details, String)] in
            guard !item.isRemoved, let details = item.details, details.removedAt == nil else { return [] }
            var roles: [(Details, String)] = []
            if details.subjectKind == "person", PrayerRoute.name(details.personName) != nil { roles.append((details, item.title)) }
            if PrayerRoute.name(details.requestedByName) != nil {
                var requester = details
                requester.subjectKind = "person"; requester.personUID = details.requestedByUID; requester.personName = details.requestedByName
                requester.associationJSON = ""
                requester.fieldUpdatedAtJSON = clockJSON(["personName": personNameClock(details, requester: true)])
                roles.append((requester, "Requested: " + item.title))
            }
            return roles
        }.sorted { newestPersonName($0.0, $1.0) }
        // A person merged in the task tracker groups under whom they became (PeopleLink).
        let linked = { (details: Details) in details.personUID.flatMap(PrayerRoute.personUID).map { roster?.current($0) ?? $0 } }
        let groups = Dictionary(grouping: candidates) { linked($0.0) ?? "name/" + Questions.fold($0.0.personName) }
        let known = roster?.byUID ?? [:]
        var people = groups.values.compactMap { rows -> Person? in
            guard let row = rows.first else { return nil }
            let uid = linked(row.0)
            let listed = uid.flatMap { known[$0] }
            let name = listed.flatMap { PrayerRoute.name($0.name) } ?? row.0.personName
            let aliases = Set(rows.map { $0.0.personName } + (uid.flatMap { priorNames[$0] } ?? []) + (listed?.aliases ?? []))
                .filter { $0 != name && PrayerRoute.name($0) != nil }.sorted()
            return Person(uid: uid, name: name,
                          requestTitle: rows.map { $0.1 }.joined(separator: "\n"), aliases: aliases,
                          lastUsedAt: rows.map { $0.0.updatedAt }.max() ?? .distantPast)
        }
        // Everyone else the task tracker knows can be chosen too, by name, with their uid.
        let present = Set(people.compactMap(\.uid))
        for (uid, person) in known where !present.contains(uid) && !person.archived {
            guard let name = PrayerRoute.name(person.name) else { continue }
            people.append(Person(uid: uid, name: name, aliases: person.aliases.filter { $0 != name && PrayerRoute.name($0) != nil }.sorted()))
        }
        return people.sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
    }
}

extension StudyActions {
    /// Suggestions come from this study's requests and, since 2026-10-18, the task tracker's
    /// roster on this device (PeopleLink): names and uids only, never its store.
    func prayerPeople() -> [Prayers.Person] {
        Prayers.people(in: prayers(), priorNames: prayerPriorNames())
    }

    func prayerPriorNames() -> [String: [String]] {
        Dictionary(grouping: fetch(HistoryEvent.self).filter { $0.kind == "prayer-person-name-prior" }, by: \.itemUID)
            .mapValues { $0.map(\.detail) }
    }

    func prayerPersonNames() -> [String: String] {
        // Recoverable removal keeps the known name too, so opening the same person needn't ask
        // again just because their last request was removed. Suggestions still use live rows.
        let candidates = Prayers.details(fetch(PrayerDetails.self)).values.flatMap { details -> [(uid: String, name: String, clock: Double, request: String)] in
            var names: [(uid: String, name: String, clock: Double, request: String)] = []
            if details.subjectKind == "person", let uid = details.personUID.flatMap(PrayerRoute.personUID), let name = PrayerRoute.name(details.personName) {
                names.append((uid, name, Prayers.personNameClock(details), details.uid))
            }
            if let uid = details.requestedByUID.flatMap(PrayerRoute.personUID), let name = PrayerRoute.name(details.requestedByName) {
                names.append((uid, name, Prayers.personNameClock(details, requester: true), details.uid))
            }
            return names
        }.sorted { a, b in (a.clock, a.request, a.name) > (b.clock, b.request, b.name) }
        let names = candidates.map { ($0.uid, $0.name) }
        return Dictionary(names, uniquingKeysWith: { first, _ in first })
    }

    /// The preview's exact snapshots authorize individual name-only requests. A name match alone
    /// is never consent, including when two people have the same display name.
    func namePrayerPerson(_ uid: String, name value: String, linkUnlinked: Bool = false,
                          selectedRequests: [String: Prayers.Details] = [:], at: Date = .now) throws {
        try requireHistoryNow()

        guard let uid = PrayerRoute.personUID(uid), let name = PrayerRoute.name(value) else {
            throw Problem.message("Choose a valid person ID and write their name")
        }
        guard !linkUnlinked else { throw Problem.message("Preview the requests and choose each one to link") }
        let isolated = ModelContext(context.container)
        let actions = StudyActions(context: isolated, device: device)
        let flags = try isolated.fetch(FetchDescriptor<QuestionFlag>())
        let rows = try isolated.fetch(FetchDescriptor<PrayerDetails>())
        let live = Set(Questions.resolvedFlags(flags).filter { $0.purposeKind == .prayer && $0.removedAt == nil }.map(\.uid))
        var resolved = Prayers.details(rows)
        for id in selectedRequests.keys {
            if let head = actions.prayerHeads(id).first { resolved[id]?.body = head.body }
        }
        for (id, base) in selectedRequests {
            guard let current = resolved[id], current == base, current.subjectKind == "person", current.personUID == nil,
                  current.removedAt == nil, live.contains(id), Questions.fold(current.personName) == Questions.fold(name) else {
                throw Problem.message("A selected request changed. Preview the requests again before linking.")
            }
        }
        let matching = resolved.values.filter {
            $0.subjectKind == "person" && $0.removedAt == nil && live.contains($0.uid)
                && ($0.personUID.flatMap(PrayerRoute.personUID) == uid
                    || selectedRequests[$0.uid] != nil)
        }
        let ids = Set(matching.map(\.uid))
        try actions.prayerTransaction {
        var changed = false
        for row in rows where ids.contains(row.uid) {
            var fields: [String] = []
            if row.personUID != uid { fields.append("personUID") }
            if row.personName != name { fields.append("personName") }
            if row.subjectKind != "person" { fields.append("subjectKind") }
            let association = Prayers.associationValue(row)
            guard !fields.isEmpty || association.subjectKind != "person" || association.personUID != uid || association.personName != name else { continue }
            fields = ["association", "subjectKind", "personUID", "personName"]
            if !row.personName.isEmpty, row.personName != name { actions.log("prayer-person-name-prior", uid, row.personName) }
            row.fieldUpdatedAtJSON = Prayers.touching(row.fieldUpdatedAtJSON, fields: fields,
                                                    all: Prayers.detailFields, previous: row.updatedAt, at: at)
            row.subjectKind = "person"; row.personUID = uid; row.personName = name; row.updatedAt = at
            row.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: at.timeIntervalSince1970, subjectKind: row.subjectKind, personUID: uid, personName: name))
            changed = true
        }
        for row in rows where live.contains(row.uid) && row.removedAt == nil {
            let requester = Prayers.requesterValue(row)
            guard requester.personUID.flatMap(PrayerRoute.personUID) == uid, requester.name != name else { continue }
            if !requester.name.isEmpty { actions.log("prayer-person-name-prior", uid, requester.name) }
            row.requestedByUID = uid; row.requestedByName = name
            row.requesterJSON = Prayers.atomicJSON(Prayers.RequesterValue(clock: at.timeIntervalSince1970, personUID: uid, name: name))
            row.fieldUpdatedAtJSON = Prayers.touching(row.fieldUpdatedAtJSON, fields: ["requester", "requestedByUID", "requestedByName"], all: Prayers.detailFields, previous: row.updatedAt, at: at)
            row.updatedAt = at; changed = true
        }
        if changed { actions.log("prayer-person-named", uid, name); try actions.savePrayerChanges() }
        }
    }

    func unlinkedPrayerRequests(named name: String) -> [PrayerItem] {
        prayers().filter { $0.details?.subjectKind == "person" && $0.details?.personUID == nil
            && Questions.fold($0.details?.personName ?? "") == Questions.fold(name) }
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    /// Standalone patches isolate unrelated edits; nested patches share the caller's transaction,
    /// including history and draft disposition, so a failed outer save rolls everything back.
    func setPrayerAssociation(_ uid: String, person: Prayers.Person?, dailyEnabled: Bool? = nil,
                              from base: Prayers.Details?, at: Date = .now) throws {
        try requireHistoryNow()

        if let person {
            guard PrayerRoute.name(person.name) != nil, person.uid == nil || person.uid.flatMap(PrayerRoute.personUID) != nil else {
                throw Problem.message("Choose a person or use a name only")
            }
        }
        let isolated = isInPrayerTransaction ? context : ModelContext(context.container)
        let actions = isInPrayerTransaction ? self : StudyActions(context: isolated, device: device,
                                                                 prayerSave: prayerSave, prayerFetchCheck: prayerFetchCheck)
        // Do not turn a failed read into an empty/new companion.
        _ = try isolated.fetch(FetchDescriptor<QuestionFlag>())
        _ = try isolated.fetch(FetchDescriptor<PrayerDetails>())
        guard let item = actions.prayer(uid), !item.isRemoved else { throw Problem.message("This prayer is no longer here") }
        let current = actions.prayerDetails(uid)
        guard current?.subjectKind == base?.subjectKind, current?.personUID == base?.personUID,
              current?.personName == base?.personName, dailyEnabled == nil || current?.dailyEnabled == base?.dailyEnabled else {
            throw Problem.message("This prayer's association or rotation changed. Open it again before saving.")
        }
        try actions.prayerTransaction {
        _ = try actions.materializePrayer(item)
        var rows = try isolated.fetch(FetchDescriptor<PrayerDetails>(predicate: #Predicate { $0.uid == uid }))
        if rows.isEmpty {
            let row = PrayerDetails(uid: uid)
            row.body = item.text.isEmpty ? item.title : item.text
            row.dailyEnabled = false
            row.createdAt = at; row.updatedAt = at
            isolated.insert(row); rows = [row]
            isolated.insert(PrayerRevision(prayerUID: uid, body: row.body, at: at))
        }
        for row in rows {
            var changed = [String]()
            func set<T: Equatable>(_ key: ReferenceWritableKeyPath<PrayerDetails, T>, _ field: String, _ value: T) {
                if row[keyPath: key] != value { row[keyPath: key] = value; changed.append(field) }
            }
            if let person {
                let newName = PrayerRoute.name(person.name)!
                if let oldUID = current?.personUID, row.personName != newName, !row.personName.isEmpty {
                    actions.log("prayer-person-name-prior", oldUID, row.personName)
                }
                let association = Prayers.associationValue(row)
                if association.subjectKind != "person" || association.personUID != person.uid.flatMap(PrayerRoute.personUID) || association.personName != newName {
                    changed += ["subjectKind", "personUID", "personName"]
                }
                set(\.subjectKind, "subjectKind", "person")
                set(\.personUID, "personUID", person.uid.flatMap(PrayerRoute.personUID))
                set(\.personName, "personName", newName)
            }
            if let dailyEnabled { set(\.dailyEnabled, "dailyEnabled", dailyEnabled) }
            if !changed.isEmpty {
                let identity = ["subjectKind", "personUID", "personName"]
                if changed.contains(where: identity.contains) {
                    changed = Array(Set(changed + identity + ["association"])).sorted()
                    row.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: at.timeIntervalSince1970, subjectKind: row.subjectKind, personUID: row.personUID, personName: row.personName))
                }
                row.fieldUpdatedAtJSON = Prayers.touching(row.fieldUpdatedAtJSON, fields: changed, all: Prayers.detailFields,
                                                        previous: row.updatedAt, at: at)
                row.updatedAt = at
            }
        }
        actions.log("prayer-association", uid)
        try actions.savePrayerChanges()
        }
    }

    /// A request from the reader carries only the verse reference, never the selected words.
    @discardableResult
    func prayForPerson(_ person: Prayers.Person, title: String, body: String, passage: PassageRef,
                       uid: String = UUID().uuidString.lowercased(), requiringMatchingExisting: Bool = false) throws -> QuestionFlag {
        try requireHistoryNow()

        guard let name = PrayerRoute.name(person.name), person.uid == nil || person.uid.flatMap(PrayerRoute.personUID) != nil,
              !passage.book.isEmpty, passage.chapter > 0, passage.verse.map({ $0 > 0 }) ?? true,
              passage.endChapter == nil, passage.endVerse.map({ $0 >= (passage.verse ?? 1) }) ?? true,
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.message("Write a request for a person and choose a passage")
        }
        var request = Prayers.Request(title: title, body: Prayers.withPassage(body, passage))
        request.subjectKind = "person"; request.personUID = person.uid.flatMap(PrayerRoute.personUID); request.personName = name
        return try addPrayer(request, uid: uid, requiringMatchingExisting: requiringMatchingExisting)
    }

    /// Only unowned live typed prayer lines are eligible. Including tombstones in ownership
    /// checks prevents a relink from stealing the history of a removed prayer.
    func prayerRelinkCandidates(_ uid: String) -> [PrayerItem] {
        prayers().filter { item in
            item.id != uid && item.kind == .typed && !item.sourceChanged && item.flag == nil && item.details == nil
                && !typedPrayerOwned(noteUID: item.note?.uid ?? "", text: item.text, except: uid)
        }
    }

    private func typedPrayerOwned(noteUID: String, text: String, except uid: String) -> Bool {
        let sourceID = Questions.typedID(note: noteUID, text: text, purpose: .prayer)
        return Questions.resolvedFlags(fetch(QuestionFlag.self)).contains {
            $0.uid != uid && ($0.uid == sourceID || ($0.kind == "typed" && $0.purposeKind == .prayer
                && $0.noteUID == noteUID && Questions.fold($0.label) == Questions.fold(text)))
        } || prayerDetails(sourceID).map { $0.uid != uid } == true
    }

    /// Explicit source choice retains the canonical UID and every answer, event and revision.
    func relinkPrayer(_ uid: String, to target: PrayerItem, at: Date = .now) throws {
        try requireHistoryNow()

        let isolated = ModelContext(context.container)
        let actions = StudyActions(context: isolated, device: device)
        guard let savedTarget = actions.prayer(target.id), savedTarget.text == target.text,
              savedTarget.note?.uid == target.note?.uid, target.note?.deletedAt == nil else {
            throw Problem.message("That source changed. Preview the prayer lines again before linking.")
        }
        try actions.relinkPrayerInContext(uid, to: savedTarget, at: at)
    }

    private func relinkPrayerInContext(_ uid: String, to target: PrayerItem, at: Date) throws {
        try requireHistoryNow()

        guard let item = prayer(uid), item.kind == .typed, item.sourceChanged, item.details != nil,
              let flag = item.flag, let note = target.note, note.deletedAt == nil,
              let current = prayers(of: note).first(where: { $0.id == target.id }), current.kind == .typed,
              current.text == target.text, current.flag == nil, current.details == nil,
              !typedPrayerOwned(noteUID: note.uid, text: current.text, except: uid) else {
            throw Problem.message("Choose a current prayer line that has no prayer history of its own")
        }
        let label = try checkedLabel(current.text, .prayer)
        // Mutate the resolved winner only: advancing stale physical duplicates too would give
        // their old answer/removal fields a new clock and could make them win again on read.
        flag.noteUID = note.uid; flag.label = label
        if flag.prayerState.isEmpty { flag.prayerState = item.isAnswered ? "answered" : "active" }
        advanceFlag(flag, at: at)
        log("prayer-relinked", uid, label)
        try context.save()
    }

    /// The saved request becomes standalone; the edited line keeps its own identity. Its old
    /// canonical ID is deliberately unchanged so today's hand and prayer evidence stay joined.
    func keepPrayerSeparate(_ uid: String, at: Date = .now) throws {
        try requireHistoryNow()

        let isolated = ModelContext(context.container)
        try StudyActions(context: isolated, device: device).keepPrayerSeparateInContext(uid, at: at)
    }

    private func keepPrayerSeparateInContext(_ uid: String, at: Date) throws {
        try requireHistoryNow()

        guard let item = prayer(uid), item.kind == .typed, item.sourceChanged, item.details != nil, let flag = item.flag else {
            throw Problem.message("Only a joined prayer whose source changed can be kept separate")
        }
        let source = PrayerDetachedSource(noteUID: flag.noteUID, sourceWords: flag.label)
        let provenance = String(data: try JSONEncoder().encode(source), encoding: .utf8)!
        flag.kind = "request"; flag.noteUID = ""
        advanceFlag(flag, at: at)
        log("prayer-kept-separate", uid, provenance)
        try context.save()
    }
}

extension AppModel {
    func prayerRelinkSnapshots(_ uid: String) -> [PrayerRelinkCandidate] {
        actions.prayerRelinkCandidates(uid).map { item in
            PrayerRelinkCandidate(prayer: item, title: item.title, heading: item.note.map { heading($0.anchor) } ?? "")
        }
    }

    /// Dismissing an unknown-person prompt is not confirmation of the URL's name hint.
    func cancelPrayerPerson() {
        if prayerRoute?.needsName == true { prayerRoute = nil }
    }

    @discardableResult
    func openPrayerURL(_ url: URL) -> Bool {
        if url.host?.lowercased() == "shared-reading" { return openSharedReadingURL(url) }
        guard let parsed = PrayerRoute.parse(url) else {
            problem = "This Words of Life prayer link is invalid. Open Prayer from the sidebar, or ask for a new link."
            return false
        }
        // the task tracker's roster names people it knows (and redirects merged ones), so a
        // linked person opens without asking for a name again (PeopleLink).
        let roster = PeopleLink.Current.shared.roster
        let route = roster.map { parsed.redirected(to: $0.current(parsed.personUID)) } ?? parsed
        let known = Dictionary((roster?.people ?? []).compactMap { person in
            PrayerRoute.personUID(person.uid).flatMap { uid in PrayerRoute.name(person.name).map { (uid, $0) } }
        }, uniquingKeysWith: { a, _ in a })
        let names = pulse.prayerPersonNames.merging(actions.prayerPersonNames()) { _, saved in saved }
            .merging(known) { _, current in current }
        showPrayer(route: route.resolving(names: names))
        return true
    }

    /// Explicit confirmation, not URL handling. With no requests yet the name stays in this
    /// study session; the next request stores it in synced PrayerDetails, without a roster file.
    func confirmPrayerPerson(_ route: PrayerRoute, name: String, linkUnlinked: Bool = false,
                             selectedRequests: [String: Prayers.Details] = [:]) -> Bool {
        guard let name = PrayerRoute.name(name), PrayerRoute.personUID(route.personUID) != nil else { return false }
        guard save(savingContext: false, { try actions.namePrayerPerson(route.personUID, name: name, linkUnlinked: linkUnlinked,
                                                 selectedRequests: selectedRequests) }) else { return false }
        pulse.prayerPersonNames[route.personUID] = name
        prayerRoute = PrayerRoute(personUID: route.personUID, personName: name, needsName: false, requestUID: route.requestUID, opensAdd: route.opensAdd)
        return true
    }
}
