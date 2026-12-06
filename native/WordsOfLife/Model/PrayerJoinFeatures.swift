import Foundation
import SwiftData

extension Prayers {
    struct Roles: Codable, Equatable, Hashable {
        var subjectKind: String
        var personUID: String?
        var personName: String
        var requestedByUID: String?
        var requestedByName: String
        var topicName: String
        init(_ value: Request) {
            subjectKind = value.subjectKind; personUID = value.personUID; personName = value.personName
            requestedByUID = value.requestedByUID; requestedByName = value.requestedByName; topicName = value.topicName
        }
        func applying(to value: Request) -> Request {
            var result = value
            result.subjectKind = subjectKind; result.personUID = personUID; result.personName = personName
            result.requestedByUID = requestedByUID; result.requestedByName = requestedByName; result.topicName = topicName
            return result
        }
    }
    struct PassageAttachment: Identifiable, Equatable {
        var id: String
        var versionUID: String
        var prayerUID: String
        var targetUID: String
        var passage: PrayerSchema.Passage
        var conflicted: Bool
    }
}

extension PrayerSchema.Passage {
    var reference: PassageRef { .init(book: book, chapter: chapter, verse: start, endVerse: end == start ? nil : end) }
    var peek: Daily.Passage { .init(book: book, chapter: chapter, start: start, end: end) }
}

extension StudyActions {
    func retainPrayerParent(_ uid: String) throws {
        try requireHistoryNow()

        try checkPrayerReads()
        guard let item = prayer(uid), !item.isRemoved else { throw Problem.message("Restore this prayer before changing it") }
        if item.details == nil { try setPrayerRoles(uid, roles: .init(Prayers.request(for: item)), from: nil) }
    }
    /// References are checked against this device's actual NASB95. No selected words are saved.
    static func validatedPrayerPassage(_ ref: PassageRef, library: Library) throws -> PrayerSchema.Passage {
        guard ref.endChapter == nil, let chapter = library.chapter(ref.book, ref.chapter),
              let first = chapter.verses.first?.number, let last = chapter.verses.last?.number else {
            throw Problem.message("Choose a passage within one available \(StudyBible.id) chapter")
        }
        let start = ref.verse ?? first, end = ref.endVerse ?? (ref.verse == nil ? last : start)
        _ = try anchor(in: chapter, start: start, end: end)
        return .init(book: ref.book, chapter: ref.chapter, start: start, end: end, sourceHash: chapter.sha256)
    }

    /// Request and attachment save once or neither survives. A recovered capture can't attach
    /// a new reference to an already-saved request merely by reusing its ID.
    @discardableResult func capturePrayer(_ input: Prayers.Request, passage: PassageRef, library: Library,
                                         uid: String = UUID().uuidString.lowercased()) throws -> QuestionFlag {
        try requireHistoryNow()

        return try prayerTransaction {
            let reference = try Self.validatedPrayerPassage(passage, library: library)
            guard prayer(uid, includeRemoved: true) == nil,
                  try prayerRead(PrayerDetails.self, #Predicate { $0.uid == uid }).isEmpty,
                  try prayerRead(PrayerRevision.self, #Predicate { $0.prayerUID == uid }).isEmpty else {
                throw Problem.message("This capture was already saved or is still arriving. Open its request to edit it.")
            }
            let flag = try addPrayer(input, uid: uid)
            _ = try attachPrayerPassage(flag.uid, reference, library: library)
            return flag
        }
    }

    func prayerPassageAttachments(_ uid: String) throws -> [Prayers.PassageAttachment] {
        let sources = try mergedPrayerUIDs(into: uid)
        let groups = Dictionary(grouping: try prayerVersions(PrayerPassageAttachment.self), by: \.targetUID)
        var result: [Prayers.PassageAttachment] = []
        for rows in groups.values {
            for row in try Self.prayerVersionHeads(rows) {
                try PrayerSchema.validate(PrayerPassageAttachment.self, row.payloadJSON)
                let p = try PrayerSchema.decode(PrayerSchema.Passage.self, row.payloadJSON)
                let suffix = "/" + p.book + "/" + String(p.chapter) + "/" + String(p.start) + "-" + String(p.end)
                guard let parent = sources.first(where: { row.targetUID == $0 + suffix }), !p.removed else { continue }
                result.append(.init(id: row.uid, versionUID: row.uid, prayerUID: parent, targetUID: row.targetUID, passage: p, conflicted: try Self.prayerVersionHeads(rows).count > 1))
            }
        }
        return result.sorted { ($0.passage.book, $0.passage.chapter, $0.passage.start, $0.id) < ($1.passage.book, $1.passage.chapter, $1.passage.start, $1.id) }
    }

    @discardableResult func attachStructuredPrayerPassage(_ uid: String, _ passage: PrayerSchema.Passage,
                                                          library: Library, from baseUID: String? = nil) throws -> PrayerPassageAttachment {
        try requireHistoryNow()

        return try prayerTransaction {
            try retainPrayerParent(uid)
            return try attachPrayerPassage(uid, passage, library: library, from: baseUID)
        }
    }

    /// Review the exact attachment heads before accepting a refreshed NASB95 source.
    @discardableResult func refreshPrayerPassage(_ uid: String, _ passage: PrayerSchema.Passage, library: Library,
                                                 baseUID: String, observed: Set<String>, resolving: Bool = false) throws -> PrayerPassageAttachment {
        try requireHistoryNow()

        return try prayerTransaction {
            try reviewPrayerPassage(uid, passage, library: library, baseUID: baseUID, observed: observed, resolving: resolving)
            let row = try attachStructuredPrayerPassage(uid, passage, library: library, from: baseUID)
            if resolving { row.mergeUIDsJSON = try PrayerSchema.json(observed.sorted().filter { $0 != baseUID }) }
            return row
        }
    }
    func reviewPrayerPassage(_ uid: String, _ passage: PrayerSchema.Passage, library: Library,
                             baseUID: String?, observed: Set<String>, resolving: Bool = false) throws {
        try requireHistoryNow()

        let current = try Self.validatedPrayerPassage(passage.reference, library: library)
        guard passage == current else { throw Problem.message("Review the current \(StudyBible.id) passage source") }
        let target = uid + "/" + passage.book + "/" + String(passage.chapter) + "/" + String(passage.start) + "-" + String(passage.end)
        let heads = try prayerVersionHeads(PrayerPassageAttachment.self, targetUID: target)
        guard Set(heads.map(\.uid)) == observed, baseUID.map({ observed.contains($0) }) ?? heads.isEmpty,
              heads.count <= 1 || resolving else { throw Problem.message("Compare the attachment's latest versions before saving") }
        try checkPrayerReads()
        guard let item = prayer(uid), !item.isRemoved else { throw Problem.message("Restore this prayer before attaching a passage") }
    }

    /// Role-only editing preserves words, schedules and rotation, including changes arriving
    /// while the sheet is open. Only the observed role tuple authorizes replacement.
    func setPrayerRoles(_ uid: String, roles: Prayers.Roles, from base: Prayers.Roles?) throws {
        try requireHistoryNow()

        try setPrayerRoles(uid, roles: roles, from: base, resolving: nil)
    }

    func prayerRoleAlternatives(_ uid: String) throws -> Set<Prayers.Roles> {
        var result = Set<Prayers.Roles>()
        for row in try prayerRead(PrayerDetails.self, #Predicate { $0.uid == uid }) {
            try Prayers.validateAtomicValues(row)
            let association = Prayers.associationValue(row), requester = Prayers.requesterValue(row)
            var value = Prayers.Request(title: "", body: "")
            value.subjectKind = association.subjectKind; value.personUID = association.personUID; value.personName = association.personName
            value.requestedByUID = requester.personUID; value.requestedByName = requester.name; value.topicName = row.topicName
            result.insert(.init(value))
        }
        return result
    }

    func setPrayerRoles(_ uid: String, roles: Prayers.Roles, from base: Prayers.Roles?, resolving reviewed: Set<Prayers.Roles>?) throws {
        try requireHistoryNow()

        try prayerTransaction {
            let request = try reviewPrayerRoles(uid, roles: roles, from: base, resolving: reviewed)
            guard let item = prayer(uid) else { throw Problem.message("This prayer is unavailable") }
            _ = try materializePrayer(item)
            var rows = try prayerRead(PrayerDetails.self, #Predicate { $0.uid == uid })
            if rows.isEmpty {
                let row = PrayerDetails(uid: uid); context.insert(row); rows = [row]
                context.insert(PrayerRevision(prayerUID: uid, body: request.body))
            }
            for row in rows { applyPrayer(request, to: row, at: .now) }
            log("prayer-roles", uid)
        }
    }

    func reviewPrayerRoles(_ uid: String, roles: Prayers.Roles, from base: Prayers.Roles?,
                           resolving reviewed: Set<Prayers.Roles>? = nil) throws -> Prayers.Request {
        try requireHistoryNow()

        try checkPrayerReads()
        guard let item = prayer(uid), !item.isRemoved else { throw Problem.message("Restore this prayer before editing its associations") }
        let current = item.details.map { _ in Prayers.Roles(Prayers.request(for: item)) }
        let alternatives = try prayerRoleAlternatives(uid)
        guard current == base, reviewed.map({ $0 == alternatives }) ?? (alternatives.count <= 1) else {
            throw Problem.message("The prayer associations changed. Review their saved versions before replacing them.")
        }
        var input = Prayers.request(for: item)
        if item.details == nil { input.dailyEnabled = false }
        return try checkedPrayer(roles.applying(to: input))
    }

}
