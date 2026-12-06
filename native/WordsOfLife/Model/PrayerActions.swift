import Foundation
import SwiftData

extension Prayers {
    /// The editor/import's request values. Answers belong to the flag, never to these details.
    struct Request: Equatable {
        var title: String
        var body: String
        var subjectKind = "topic"
        var personUID: String?
        var personName = ""
        var requestedByUID: String?
        var requestedByName = ""
        var topicName = ""
        var category = "personal"
        var priority = "normal"
        var prayOnKind = "none"
        var prayOnValue = ""
        var createdOn: String?
        var dealKey = ""
        var isMonument = false
        var dailyEnabled = true
    }
}

extension StudyActions {
    // MARK: Request words (immutable revisions, just as notes)

    func prayerRevisions(_ uid: String) -> [PrayerRevision] {
        let rows = fetch(PrayerRevision.self, #Predicate { $0.prayerUID == uid })
        return Self.prayerHeadsOrder(rows)
    }

    private static func prayerHeadsOrder(_ rows: [PrayerRevision]) -> [PrayerRevision] {
        // A physical duplicate revision doesn't make an extra concurrent head.
        let unique = Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { a, b in
            (a.at, a.body, a.author) >= (b.at, b.body, b.author) ? a : b
        }).values
        return unique.sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }
    }

    static func prayerHeads(among revisions: [PrayerRevision]) -> [PrayerRevision] {
        let all = prayerHeadsOrder(revisions)
        var replaced = Set(all.compactMap(\.baseUID))
        for row in all { replaced.formUnion(row.mergedUIDs) }
        return all.filter { !replaced.contains($0.uid) }
    }

    func prayerHeads(_ uid: String) -> [PrayerRevision] { Self.prayerHeads(among: prayerRevisions(uid)) }

    func checkedPrayerBody(_ value: String) throws -> String {
        let body = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.count <= Prayers.bodyLimit else {
            throw Problem.message("Write a prayer between 1 and \(Prayers.bodyLimit) characters")
        }
        return body
    }

    /// Exact calendar days only. A lenient DateFormatter would normalize 31 February.
    static func checkPrayerDay(_ day: String) throws {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        guard day.count == 10, let date = f.date(from: day), f.string(from: date) == day else {
            throw Problem.message("A prayer day is an exact date, yyyy-MM-dd")
        }
    }

    func checkedPrayer(_ input: Prayers.Request) throws -> Prayers.Request {
        var request = input
        request.title = try checkedLabel(input.title, .prayer)
        guard !request.title.isEmpty else { throw Problem.message("Give the prayer a title") }
        request.body = try checkedPrayerBody(input.body)
        guard Prayers.subjects.contains(request.subjectKind), Prayers.categories.contains(request.category),
              Prayers.priorities.contains(request.priority) else { throw Problem.message("Choose a prayer subject, category and priority") }
        request.personName = input.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        request.personUID = try input.personUID.flatMap { $0.isEmpty ? nil : try PrayerSchema.personUID($0) }
        if request.subjectKind == "person", request.personUID == nil && request.personName.isEmpty {
            throw Problem.message("Choose a person or write their name")
        }
        if request.subjectKind != "person" { request.personUID = nil; request.personName = "" }
        guard request.personName.count <= 300, request.dealKey.count <= 1000 else { throw Problem.message("Keep the person's name and prayer key short") }
        switch request.prayOnKind {
        case "none": request.prayOnValue = ""
        case "date": try Self.checkPrayerDay(request.prayOnValue)
        case "weekday":
            let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            guard days.contains(request.prayOnValue.lowercased()) else { throw Problem.message("Pray on a named weekday or exact date") }
            request.prayOnValue = request.prayOnValue.lowercased()
        default: throw Problem.message("Pray on none, weekday or date")
        }
        if let uid = request.requestedByUID { request.requestedByUID = try PrayerSchema.personUID(uid) }
        guard request.requestedByName.count <= 300, request.topicName.count <= 300 else { throw Problem.message("Keep association names within 300 characters") }
        if let day = request.createdOn { try Self.checkPrayerDay(day) }
        return request
    }

    @discardableResult
    func addPrayer(_ input: Prayers.Request, uid: String = UUID().uuidString.lowercased(), author: String = "",
                   at: Date = .now, requiringMatchingExisting: Bool = false) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            let request = try checkedPrayer(input)
            guard !uid.isEmpty else { throw Problem.message("A prayer needs an ID") }
            if let flag = questionFlag(uid) {
                guard flag.kind == "request", flag.purposeKind == .prayer else { throw Problem.message("That ID belongs to another kind of mark") }
                if requiringMatchingExisting {
                    try checkPrayerReads(includeEvents: false)
                    guard let existing = prayer(uid), !existing.isRemoved, existing.details != nil,
                          prayerHeads(uid).count == 1,
                          try checkedPrayer(Prayers.request(for: existing)) == request else {
                        throw Problem.message("This draft's request ID already has different saved words or settings. Your draft is kept; review an edit of the saved request or start an independent request.")
                    }
                }
                // Never resurrect a request removed here on an importer rerun.
                return flag
            }
            let flag = QuestionFlag(uid: uid, kind: "request", purpose: .prayer)
            flag.label = request.title
            flag.createdAt = at; flag.updatedAt = at
            flag.prayerState = request.isMonument ? "answered" : "active"
            let details = PrayerDetails(uid: uid)
            details.createdAt = at; details.updatedAt = at
            applyPrayer(request, to: details, at: at)
            context.insert(flag)
            context.insert(details)
            context.insert(PrayerRevision(prayerUID: uid, body: request.body, author: author, at: at))
            if request.isMonument { _ = try preservePrayerAnswer(flag) }
            log("prayer-created", uid, request.title)
            do { try savePrayerChanges() } catch { throw error }
            return flag

        }
    }

    @discardableResult
    func addPrayer(title: String, body: String, uid: String = UUID().uuidString.lowercased(), author: String = "") throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            try addPrayer(Prayers.Request(title: title, body: body), uid: uid, author: author)

        }
    }

    /// Metadata edits touch only fields that changed. Clocks let independent edits to duplicate
    /// details converge field by field; the request's words still come from its revision heads.
    func applyPrayer(_ request: Prayers.Request, to details: PrayerDetails, at: Date) {
        var changed: [String] = []
        let association = Prayers.associationValue(details)
        let schedule = Prayers.scheduleValue(details)
        let requester = Prayers.requesterValue(details)
        // CloudKit can leave these mirrors ahead of or behind the atomic tuple. Compare the
        // requested tuple to the authoritative value before repairing any mirror.
        let associationChanged = details.associationJSON.isEmpty || association.subjectKind != request.subjectKind
            || association.personUID != request.personUID || association.personName != request.personName
        let scheduleChanged = details.scheduleJSON.isEmpty || schedule.kind != request.prayOnKind || schedule.value != request.prayOnValue
        let requesterChanged = details.requesterJSON.isEmpty || requester.personUID != request.requestedByUID || requester.name != request.requestedByName
        func set<T: Equatable>(_ key: ReferenceWritableKeyPath<PrayerDetails, T>, _ name: String, _ value: T) {
            if details[keyPath: key] != value { changed.append(name); details[keyPath: key] = value }
        }
        details.subjectKind = request.subjectKind; details.personUID = request.personUID; details.personName = request.personName
        set(\.body, "body", request.body)
        set(\.category, "category", request.category)
        set(\.priority, "priority", request.priority)
        details.prayOnKind = request.prayOnKind; details.prayOnValue = request.prayOnValue
        set(\.createdOn, "createdOn", request.createdOn)
        set(\.dealKey, "dealKey", request.dealKey)
        set(\.isMonument, "isMonument", request.isMonument)
        set(\.dailyEnabled, "dailyEnabled", request.dailyEnabled)
        details.requestedByUID = request.requestedByUID; details.requestedByName = request.requestedByName
        set(\.topicName, "topicName", request.topicName)
        if associationChanged { changed += ["association", "subjectKind", "personUID", "personName"] }
        if scheduleChanged { changed += ["schedule", "prayOnKind", "prayOnValue"] }
        if requesterChanged { changed += ["requester", "requestedByUID", "requestedByName"] }
        details.fieldUpdatedAtJSON = Prayers.touching(details.fieldUpdatedAtJSON, fields: changed, all: Prayers.detailFields,
                                                     previous: details.updatedAt, at: at)
        if changed.contains("association") { details.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: at.timeIntervalSince1970, subjectKind: request.subjectKind, personUID: request.personUID, personName: request.personName)) }
        if changed.contains("schedule") { details.scheduleJSON = Prayers.atomicJSON(Prayers.ScheduleValue(clock: at.timeIntervalSince1970, kind: request.prayOnKind, value: request.prayOnValue)) }
        if changed.contains("requester") { details.requesterJSON = Prayers.atomicJSON(Prayers.RequesterValue(clock: at.timeIntervalSince1970, personUID: request.requestedByUID, name: request.requestedByName)) }
        if !changed.isEmpty { details.updatedAt = at }
    }

    /// Edit from the head actually seen. A stale/offline base makes another head; nothing is
    /// silently merged or lost. Only explicit `resolving` closes other branches.
    @discardableResult
    func editPrayer(_ flag: QuestionFlag, from base: PrayerRevision?, body value: String, resolving: [String] = [],
                    author: String = "", at: Date = .now) throws -> PrayerRevision {
        try requireHistoryNow()

        return try prayerTransaction {
            let (revision, changed) = try revisePrayer(flag, from: base, body: value, resolving: resolving, author: author, at: at)
            if changed { try savePrayerChanges() }
            return revision

        }
    }

    private func revisePrayer(_ flag: QuestionFlag, from base: PrayerRevision?, body value: String, resolving: [String],
                              author: String, at: Date) throws -> (PrayerRevision, Bool) {
        try requireHistoryNow()

        guard flag.purposeKind == .prayer, flag.removedAt == nil, prayerDetails(flag.uid)?.removedAt == nil else {
            throw Problem.message("Restore the prayer before editing it")
        }
        let body = try checkedPrayerBody(value)
        let revisions = prayerRevisions(flag.uid)
        guard base != nil || revisions.isEmpty else { throw Problem.message("Name the observed prayer revision before editing its words") }
        let have = Set(revisions.map(\.uid))
        guard base.map({ $0.prayerUID == flag.uid && have.contains($0.uid) }) ?? true,
              resolving.allSatisfy({ have.contains($0) }) else { throw Problem.message("Those revisions belong to another prayer or aren't here yet") }
        if let base, base.body == body, resolving.isEmpty { return (base, false) }
        let revision = PrayerRevision(prayerUID: flag.uid, baseUID: base?.uid, merges: resolving.filter { $0 != base?.uid },
                                      body: body, author: author, at: at)
        context.insert(revision)
        let uid = flag.uid
        for d in fetch(PrayerDetails.self, #Predicate { $0.uid == uid }) {
            d.fieldUpdatedAtJSON = Prayers.touching(d.fieldUpdatedAtJSON, fields: ["body"], all: Prayers.detailFields,
                                                  previous: d.updatedAt, at: at)
            d.body = body; d.updatedAt = at
        }
        log("prayer-edited", flag.uid, flag.label)
        return (revision, true)
    }

    /// A replay can already have its own live head without winning the display's timestamp order.
    func prayerEditAlreadySaved(_ uid: String, from baseUID: String?, body: String, resolving: [String]) -> Bool {
        guard let baseUID else { return false }
        return prayerHeads(uid).contains { head in
            head.baseUID == baseUID && head.body == body
                && resolving.allSatisfy { $0 == baseUID || head.mergedUIDs.contains($0) }
        }
    }

    /// Save reviewed words, metadata and an ink/request label together. A surviving offline head
    /// may remain the displayed body; it must not refuse this save after a revision is durable.
    func editPrayerDetails(_ flag: QuestionFlag, _ input: Prayers.Request, from base: PrayerRevision?,
                           resolving: [String] = [], author: String = "", at: Date = .now) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let flag = flagForChange(flag)
            let request = try checkedPrayer(input)
            let uid = flag.uid
            guard flag.purposeKind == .prayer, flag.removedAt == nil,
                let current = prayerDetails(uid), current.removedAt == nil
            else {
                throw Problem.message("Restore the prayer details before editing them")
            }
            let sourceTitle = String((prayer(uid)?.title ?? flag.label).prefix(Questions.labelLimit))
            guard flag.kind != "typed" || request.title == sourceTitle else {
                throw Problem.message("A typed prayer's title is its source line; use editNote to change it")
            }
            do {
                if (current.body != request.body || !resolving.isEmpty)
                    && !prayerEditAlreadySaved(uid, from: base?.uid, body: request.body, resolving: resolving)
                {
                    _ = try revisePrayer(flag, from: base, body: request.body, resolving: resolving, author: author, at: at)
                }
                for row in fetch(PrayerDetails.self, #Predicate { $0.uid == uid }) { applyPrayer(request, to: row, at: at) }
                if flag.kind != "typed", flag.label != request.title { try label(flag, request.title, at: at, saving: false) }
                if request.isMonument {
                    _ = try recordPrayerAnswer(flag, text: nil, noteUID: nil, on: .some(flag.prayerAnsweredOn), at: flag.answeredAt)
                    advanceFlag(flag, at: at)
                }
                log("prayer-details", uid, flag.label)
                try savePrayerChanges()
            } catch { throw error }

        }
    }

    /// Update the request metadata, preserving the companion's identity and removal history.
    func setPrayerDetails(_ flag: QuestionFlag, _ input: Prayers.Request, at: Date = .now) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let flag = flagForChange(flag)
            let request = try checkedPrayer(input)
            guard flag.purposeKind == .prayer, flag.removedAt == nil else { throw Problem.message("Restore the prayer first") }
            let uid = flag.uid
            var rows = fetch(PrayerDetails.self, #Predicate { $0.uid == uid })
            guard prayerDetails(uid)?.removedAt == nil else { throw Problem.message("Restore the prayer details first") }
            // Words can only change through a revision, not a mutable metadata save.
            if let current = prayerDetails(uid), current.body != request.body { throw Problem.message("Save changed prayer words as a revision") }
            if rows.isEmpty { let d = PrayerDetails(uid: uid); context.insert(d); rows = [d] }
            for row in rows { applyPrayer(request, to: row, at: at) }
            if flag.kind == "request" || request.isMonument {
                if flag.kind == "request" { flag.label = request.title }
                if request.isMonument { _ = try recordPrayerAnswer(flag, text: nil, noteUID: nil, on: .some(flag.prayerAnsweredOn), at: flag.answeredAt) }
                advanceFlag(flag, at: at)
            }
            log("prayer-details", uid, flag.label)
            try savePrayerChanges()

        }
    }

    // MARK: All sources share flag actions

    @discardableResult
    func materializePrayer(_ item: PrayerItem) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            if let flag = questionFlag(item.id) ?? item.flag { return flag }
            guard item.kind == .typed, let note = item.note, note.deletedAt == nil,
                let current = question(item.id), current.purpose == .prayer
            else {
                throw Problem.message("The prayer's words changed. Relink it before adding it to daily prayers.")
            }
            let flag = QuestionFlag(uid: item.id, kind: "typed", noteUID: note.uid, purpose: .prayer)
            flag.label = item.text
            flag.createdAt = item.since
            // A legacy Answered: line keeps its answer state when its source later changes. An open
            // Prayer: line stays open, without an invented answer timestamp.
            if item.answeredLine { flag.prayerState = "answered" }
            context.insert(flag)
            return flag
        }
    }

    @discardableResult
    func addToDailyPrayers(_ item: PrayerItem, subjectKind: String? = nil, personUID: String? = nil,
                          personName: String = "", at: Date = .now) throws -> PrayerDetails {
        try requireHistoryNow()

        return try prayerTransaction {
            let current = prayerDetails(item.id)
            let linking = subjectKind != nil || personUID != nil || !personName.isEmpty
            var input = Prayers.Request(
                title: String(item.title.prefix(Questions.labelLimit)), body: current?.body ?? (item.text.isEmpty ? item.title : item.text))
            input.subjectKind = subjectKind ?? (linking ? "person" : current?.subjectKind ?? "topic")
            input.personUID = linking ? personUID : current?.personUID
            input.personName = linking ? personName : current?.personName ?? ""
            let request = try checkedPrayer(input)
            guard !item.isRemoved else { throw Problem.message("Restore the prayer first") }
            let flag = try materializePrayer(item)
            let uid = flag.uid
            let existing = fetch(PrayerDetails.self, #Predicate { $0.uid == uid })
            if let first = existing.first {
                guard Prayers.details(existing)[uid]?.removedAt == nil else { throw Problem.message("Restore the prayer details first") }
                var changedAny = false
                for row in existing {
                    var changed: [String] = []
                    if !row.dailyEnabled { changed.append("dailyEnabled") }
                    if row.subjectKind != request.subjectKind { changed.append("subjectKind") }
                    if row.personUID != request.personUID { changed.append("personUID") }
                    if row.personName != request.personName { changed.append("personName") }
                    guard !changed.isEmpty else { continue }
                    if changed.contains(where: { ["subjectKind", "personUID", "personName"].contains($0) }) {
                        changed += ["association", "subjectKind", "personUID", "personName"]
                    }
                    row.fieldUpdatedAtJSON = Prayers.touching(
                        row.fieldUpdatedAtJSON, fields: changed, all: Prayers.detailFields,
                        previous: row.updatedAt, at: at)
                    row.dailyEnabled = true
                    row.subjectKind = request.subjectKind; row.personUID = request.personUID; row.personName = request.personName
                    row.associationJSON = Prayers.atomicJSON(
                        Prayers.AssociationValue(
                            clock: at.timeIntervalSince1970, subjectKind: request.subjectKind, personUID: request.personUID, personName: request.personName))
                    row.updatedAt = at
                    changedAny = true
                }
                if changedAny {
                    log("prayer-daily-enabled", uid, item.title)
                    try savePrayerChanges()
                }
                return first
            }
            let d = PrayerDetails(uid: uid)
            d.createdAt = at; d.updatedAt = at
            applyPrayer(request, to: d, at: at)
            context.insert(d)
            log("prayer-daily-enabled", uid, item.title)
            try savePrayerChanges()
            return d

        }
    }

    @discardableResult
    func answer(_ item: PrayerItem, text: String? = nil, noteUID: String?? = nil,
                on: String?? = nil, at: Date? = .now) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            try checkAnswer(text: text, noteUID: noteUID)
            guard !item.isRemoved else { throw Problem.message("Restore the prayer before answering it") }
            if let on, let day = on { try Self.checkPrayerDay(day) }
            let flag = try materializePrayer(item)
            return try answer(flag, text: text, noteUID: noteUID, title: item.title, on: on, at: at)

        }
    }

    func reopen(_ item: PrayerItem) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            try reopen(materializePrayer(item))
        }
    }

    func restPrayer(_ item: PrayerItem) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            guard !item.isRemoved, !item.isAnswered else { throw Problem.message("Only an active prayer can rest") }
            if item.isResting { return }
            let flag = try materializePrayer(item)
            let uid = flag.uid
            flag.prayerState = "resting"
            try appendPrayerState(flag, state: "resting")
            advanceFlag(flag)
            log("prayer-resting", uid, flag.label)
            try savePrayerChanges()

        }
    }

    /// Explicitly remove/restore the prayer, including a typed prayer. Editing/removing its
    /// source line never transfers its events to another line.
    func removePrayer(_ item: PrayerItem, restore: Bool = false) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let flag = try materializePrayer(item)
            let uid = flag.uid, at = Date.now
            flag.removedAt = restore ? nil : at
            advanceFlag(flag, at: at)
            for row in fetch(PrayerDetails.self, #Predicate { $0.uid == uid }) {
                row.fieldUpdatedAtJSON = Prayers.touching(
                    row.fieldUpdatedAtJSON, fields: ["removedAt"], all: Prayers.detailFields,
                    previous: row.updatedAt, at: at)
                row.removedAt = restore ? nil : at; row.updatedAt = at
            }
            log(restore ? "prayer-restored" : flag.kind == "ink" ? "prayer-unflagged" : "prayer-removed", uid, flag.label)
            try savePrayerChanges()

        }
    }

    func label(_ item: PrayerItem, _ text: String) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            guard item.kind != .typed, let flag = item.flag else { throw Problem.message("A typed prayer's words are its line in the note: change them there") }
            try label(flag, text)

        }
    }

    // MARK: Developments and actual prayer (never deal a hand here)

    @discardableResult
    func updatePrayer(_ item: PrayerItem, on day: String, text: String, uid: String = UUID().uuidString.lowercased()) throws -> PrayerUpdate {
        try requireHistoryNow()

        return try prayerTransaction {
            try Self.checkPrayerDay(day)
            let body = try checkedPrayerBody(text)
            guard !item.isRemoved else { throw Problem.message("Restore the prayer first") }
            let copies = fetch(PrayerUpdate.self, #Predicate { $0.uid == uid })
            if let existing = copies.first {
                guard copies.allSatisfy({ $0.prayerUID == item.id && $0.on == day && $0.text == body }) else {
                    throw Problem.message("That prayer update ID is already used for a different request, day or text")
                }
                return existing
            }
            let flag = try materializePrayer(item)
            let row = PrayerUpdate(uid: uid, prayerUID: flag.uid, on: day, text: body)
            context.insert(row)
            log("prayer-update", flag.uid, day)
            try savePrayerChanges()
            return row

        }
    }

    /// One logical target/day event. Tapping an imported event upgrades its evidence; removed
    /// duplicates cannot make a live tap disappear. No update, answer or hand calls this.
    @discardableResult
    func prayed(prayerUID: String? = nil, personUID: String? = nil, on day: String, evidence: String = "tapped") throws -> PrayerEvent {
        try requireHistoryNow()

        return try prayerTransaction {
            try Self.checkPrayerDay(day)
            guard (prayerUID == nil) != (personUID == nil), !(prayerUID ?? personUID ?? "").isEmpty,
                ["tapped", "imported"].contains(evidence)
            else { throw Problem.message("Prayed needs one prayer or person and its evidence") }
            let personUID = try personUID.map(PrayerSchema.personUID)
            if let prayerUID {
                guard let item = prayer(prayerUID), !item.isRemoved else { throw Problem.message("No live prayer with that ID") }
                _ = try materializePrayer(item)
            }
            let key = Self.prayerEventKey(prayerUID: prayerUID, personUID: personUID, on: day)
            let changes = try prayerVersionHeads(PrayerEventChange.self, targetUID: key)
            if try changes.contains(where: { try PrayerSchema.decode(PrayerSchema.EventStatus.self, $0.payloadJSON).cancelled }) {
                throw Problem.message("This prayed record was cancelled; explicitly restore it first")
            }
            let copies = fetch(PrayerEvent.self).filter { $0.on == day && $0.prayerUID == prayerUID && $0.personUID == personUID }
            if let row = copies.sorted(by: {
                if ($0.removedAt == nil) != ($1.removedAt == nil) { return $0.removedAt == nil }
                return ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid)
            }).first {
                let live = copies.contains { $0.removedAt == nil }
                let tapped = copies.contains { $0.evidence == "tapped" }
                if live && (tapped || evidence == "imported") { return row }
                for copy in copies {
                    copy.removedAt = nil
                    copy.evidence = tapped || evidence == "tapped" ? "tapped" : "imported"
                    copy.updatedAt = .now
                }
                log("prayed", prayerUID ?? personUID ?? "", day)
                try savePrayerChanges()
                return row
            }
            let row = PrayerEvent(prayerUID: prayerUID, personUID: personUID, on: day, evidence: evidence)
            context.insert(row)
            log("prayed", prayerUID ?? personUID ?? "", day)
            try savePrayerChanges()
            return row

        }
    }

    func removePrayerEvent(_ event: Prayers.Event, restore: Bool = false) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let key = Self.prayerEventKey(prayerUID: event.prayerUID, personUID: event.personUID, on: event.on)
            let heads = try prayerVersionHeads(PrayerEventChange.self, targetUID: key)
            _ = try savePrayerVersion(
                PrayerEventChange.self, targetUID: key,
                payload: PrayerSchema.EventStatus(cancelled: !restore), from: heads.first?.uid,
                resolving: heads.dropFirst().map(\.uid))
            log(restore ? "prayed-restored" : "prayed-removed", event.id, event.on)
            try savePrayerChanges()

        }
    }

    @discardableResult
    func setPrayerSettings(timeZoneID: String, quota: Int = 5, perCategory: Int = 1, at: Date = .now) throws -> PrayerSettings {
        try requireHistoryNow()

        return try prayerTransaction {
            guard TimeZone(identifier: timeZoneID) != nil, (1...100).contains(quota), (1...100).contains(perCategory) else {
                throw Problem.message("Choose a time zone and prayer limits between 1 and 100")
            }
            var rows = fetch(PrayerSettings.self).filter { $0.uid == PrayerSettings.singletonUID }
            if let first = rows.first,
                rows.allSatisfy({
                    $0.timeZoneID == timeZoneID && $0.quota == quota && $0.perCategory == perCategory && $0.removedAt == nil && $0.setupConfirmed
                })
            {
                return first
            }
            if rows.isEmpty { let row = PrayerSettings(); row.createdAt = at; row.updatedAt = at; context.insert(row); rows = [row] }
            for row in rows {
                var changed: [String] = []
                if row.timeZoneID != timeZoneID { changed.append("timeZoneID") }
                if row.quota != quota { changed.append("quota") }
                if row.perCategory != perCategory { changed.append("perCategory") }
                if row.removedAt != nil { changed.append("removedAt") }
                if !row.setupConfirmed { changed.append("setupConfirmed") }
                row.fieldUpdatedAtJSON = Prayers.touching(
                    row.fieldUpdatedAtJSON, fields: changed, all: Prayers.settingsFields,
                    previous: row.updatedAt, at: at)
                row.setupConfirmed = true
                row.timeZoneID = timeZoneID; row.quota = quota; row.perCategory = perCategory; row.removedAt = nil
                if !changed.isEmpty { row.updatedAt = at }
            }
            log("prayer-settings", PrayerSettings.singletonUID, timeZoneID)
            try savePrayerChanges()
            return rows[0]

        }
    }
}
