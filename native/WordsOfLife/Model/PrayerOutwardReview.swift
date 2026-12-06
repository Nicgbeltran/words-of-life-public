import Foundation

/// Freeze both writing and all associated identities at review, including merged sources.
struct PrayerOutwardSnapshot: Identifiable, Equatable {
    var id: String
    var words: String
    var recipientUID: String?
    var recipientName: String
    var roles: [String: Set<Prayers.Roles>]
    var personUIDs: [String] {
        Set(roles.values.flatMap { $0 }.flatMap { [$0.personUID, $0.requestedByUID].compactMap { $0 } }).sorted()
    }
}

extension StudyActions {
    func prayerOutwardSnapshot(_ uid: String) throws -> PrayerOutwardSnapshot {
        try requireHistoryNow()

        try checkPrayerReads()
        guard let item = prayer(uid), !item.isRemoved else { throw Problem.message("This prayer is unavailable. Review it again.") }
        var roles: [String: Set<Prayers.Roles>] = [:]
        for source in try mergedPrayerUIDs(into: uid) {
            guard let parent = prayer(source, includeRemoved: true) else { throw Problem.message("This prayer's associations are still arriving") }
            var alternatives = try prayerRoleAlternatives(source)
            if parent.kind == .request && alternatives.isEmpty { throw Problem.message("This prayer's associations are still arriving") }
            alternatives.insert(.init(Prayers.request(for: parent)))
            roles[source] = alternatives
        }
        return .init(id: uid, words: item.details?.body ?? item.title,
                     recipientUID: item.details?.personUID, recipientName: item.details?.personName ?? "", roles: roles)
    }

    func checkPrayerOutwardReview(_ observed: PrayerOutwardSnapshot) throws {
        guard try prayerOutwardSnapshot(observed.id) == observed else {
            throw Problem.message("The request words or associations changed. Review the current request before continuing.")
        }
    }

    func checkPrayerTaskHandoff(_ draft: PrayerTaskHandoff, reviewed: PrayerOutwardSnapshot,
                                on day: String, overriding: Set<String> = []) throws {
        try checkPrayerOutwardReview(reviewed)
        guard draft.prayerUID == reviewed.id, let target = PrayerRoute.personUID(draft.personUID),
              target == reviewed.recipientUID.flatMap(PrayerRoute.personUID) else {
            throw Problem.message("The task draft's recipient changed. Review the current recipient before continuing.")
        }
        try checkPrayerBoundaries(prayerUID: draft.prayerUID, personUIDs: [target],
                                  kind: draft.action == .call ? "contact" : "text-discussion", on: day, overriding: overriding)
    }

    func checkPrayerSharing(_ observed: PrayerOutwardSnapshot, on day: String, overriding: Set<String> = []) throws {
        try checkPrayerOutwardReview(observed)
        try checkPrayerBoundaries(prayerUID: observed.id, personUIDs: observed.personUIDs,
                                  kind: "sharing", on: day, overriding: overriding)
    }
}
