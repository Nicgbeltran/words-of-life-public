import Foundation

/// Read snapshots and human-reviewed actions. These never infer prayer from a link or merge.
enum PrayerReviewWorkflows {
    /// Every row is rechecked, including rows saved during an older attempt. An existing ID
    /// proves identity only; it does not prove the currently reviewed words were applied.
    @MainActor static func savePaste(_ actions: StudyActions, rows: [PrayerUI.PasteRow]) throws {
        try actions.prayerTransaction {
            for row in rows {
                let uid = "request/" + row.id
                if row.saved && actions.prayer(uid, includeRemoved: true) == nil {
                    throw StudyActions.Problem.message("A previously saved pasted request has not arrived. Keep this draft and retry after sync.")
                }
                var request = Prayers.Request(title: row.title, body: row.body)
                request.subjectKind = row.subjectKind; request.personName = row.name; request.personUID = row.personUID
                _ = try actions.addPrayer(request, uid: uid, requiringMatchingExisting: true)
            }
        }
    }
    struct MergeReview: Equatable {
        var sourceUID: String
        var destinationUID: String
        var source: Prayers.Request
        var destination: Prayers.Request
        var sourceAnswer: String
        var destinationAnswer: String
        var sourceState: String
        var destinationState: String
        var manifest: [String: [String]]
        var destinationManifest: [String: [String]]
    }
    static func duplicateReason(_ a: PrayerItem, _ b: PrayerItem) -> String? {
        guard a.id != b.id, !a.isRemoved, !b.isRemoved else { return nil }
        func key(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
        let title = key(a.title)
        if !title.isEmpty && title == key(b.title) { return "Same title; review the people and words separately." }
        if let person = a.details?.personUID, person == b.details?.personUID,
           !key(a.details?.body ?? "").isEmpty, key(a.details?.body ?? "") == key(b.details?.body ?? "") {
            return "Same linked person and request words; this is only a suggestion."
        }
        return nil
    }
    @MainActor static func reviewMerge(_ actions: StudyActions, source: String, destination: String) throws -> MergeReview {
        try actions.checkPrayerReads()
        guard source != destination, try actions.canonicalPrayerUID(source) == source,
              try actions.canonicalPrayerUID(destination) == destination,
              let a = actions.prayer(source), let b = actions.prayer(destination) else {
            throw StudyActions.Problem.message("Choose two separate live requests; review an existing redirect first.")
        }
        return MergeReview(sourceUID: source, destinationUID: destination,
                           source: Prayers.request(for: a), destination: Prayers.request(for: b),
                           sourceAnswer: a.answer, destinationAnswer: b.answer,
                           sourceState: a.historyState ?? a.flag?.prayerState ?? "",
                           destinationState: b.historyState ?? b.flag?.prayerState ?? "",
                           manifest: try actions.prayerMergeManifest(source), destinationManifest: try actions.prayerMergeManifest(destination))
    }
    @MainActor static func merge(_ actions: StudyActions, reviewed: MergeReview, reason: String) throws {
        try actions.prayerTransaction {
            guard try reviewMerge(actions, source: reviewed.sourceUID, destination: reviewed.destinationUID) == reviewed else {
                throw StudyActions.Problem.message("A request or its history changed after review. Refresh and review both again.")
            }
            _ = try actions.mergePrayers(sourceUID: reviewed.sourceUID, destinationUID: reviewed.destinationUID,
                                        reviewedManifest: reviewed.manifest, reason: reason)
        }
    }
    @MainActor static func promote(_ actions: StudyActions, handUID: String, index: Int, title: String,
                                   request: Prayers.Request, newUID: String, from baseUID: String? = nil, resolving: [String] = []) throws {
        try actions.prayerTransaction {
            try actions.checkPrayerReads()
            let heads = try actions.prayerVersionHeads(PrayerHandAlias.self, targetUID: handUID + "/" + String(index))
            let observed = Set([baseUID].compactMap { $0 } + resolving)
            guard Set(heads.map(\.uid)) == observed else {
                throw StudyActions.Problem.message("This entry was linked since you opened it. Review its current link first.")
            }
            _ = try actions.addPrayer(request, uid: newUID, requiringMatchingExisting: true)
            _ = try actions.linkHistoricalPrayerEntry(.init(handUID: handUID, index: index, originalTitle: title, prayerUID: newUID), from: baseUID, resolving: resolving)
        }
    }
    @MainActor static func permissionForCopy(_ actions: StudyActions, prayerUID: String, preview: PrayerSharingPreview,
                                            selected: String, day: String, reviewed: PrayerOutwardSnapshot? = nil,
                                            overriding: Set<String> = []) throws -> PrayerSchema.Permission {
        if let reviewed {
            guard reviewed.id == prayerUID else { throw StudyActions.Problem.message("Review the request being shared") }
            try actions.checkPrayerSharing(reviewed, on: day, overriding: overriding)
        }
        guard try actions.maySharePrayer(prayerUID, audience: preview.audience, on: day, overriding: overriding),
              let row = try actions.prayerVersionHeads(PrayerSharingPermission.self, targetUID: prayerUID).first else {
            throw StudyActions.Problem.message("Sharing is private by default. Review permission, its audience, expiry and any disclosure boundary before copying.")
        }
        let p = try PrayerSchema.decode(PrayerSchema.Permission.self, row.payloadJSON)
        try actions.checkPrayerReads(includeEvents: false)
        guard let current = actions.prayer(prayerUID), (current.details?.body ?? current.title).contains(selected),
              !selected.isEmpty, p.wording.contains(selected),
              try PrayerSharingPreview.make(source: current.details?.body ?? current.title, selected: selected, audience: preview.audience, redactions: preview.redactedTerms) == preview else {
            throw StudyActions.Problem.message("The selected words must still be in this request and in the permitted wording. Review permission again.")
        }
        return p
    }
}
