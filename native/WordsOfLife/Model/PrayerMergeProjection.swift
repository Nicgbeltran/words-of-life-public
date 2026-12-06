import Foundation

/// Batch redirect projection. Original records/hand references remain unchanged.
struct PrayerMergeProjection {
    var redirects: [String: String] = [:]
    func canonical(_ uid: String) throws -> String {
        var next = uid, seen = Set<String>()
        while let destination = redirects[next] {
            guard seen.insert(next).inserted else { throw StudyActions.Problem.message("Prayer redirects form a cycle; review merges first.") }
            next = destination
        }
        return next
    }
    @MainActor init(_ actions: StudyActions) throws {
        for (uid, rows) in Dictionary(grouping: try actions.prayerVersions(PrayerRequestRedirect.self), by: \.targetUID) {
            let heads = try StudyActions.prayerVersionHeads(rows)
            guard heads.count <= 1 else { throw StudyActions.Problem.message("Conflicting prayer merges need review.") }
            if let head = heads.first {
                let value = try PrayerSchema.decode(PrayerSchema.Redirect.self, head.payloadJSON)
                if !value.removed { redirects[uid] = value.destinationUID }
            }
        }
        for uid in redirects.keys { _ = try canonical(uid) }
    }
}
