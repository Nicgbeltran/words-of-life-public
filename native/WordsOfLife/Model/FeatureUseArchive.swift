import Foundation
import SwiftData

@MainActor
enum FeatureUseArchive {
    static func rows(_ raw: [FeatureUse]) -> [[String: Any]] {
        FeatureUse.resolved(raw.filter { FeatureCatalog(rawValue: $0.featureID) != nil }).map {
            ["id": $0.uid, "feature_id": $0.featureID, "device_id": $0.deviceID, "device_kind": $0.deviceKind,
             "bucket": $0.bucket, "count": $0.count, "updated_at": StudyExport.iso($0.updatedAt)]
        }
    }

    static func starts(_ raw: [FeatureUse]) -> [[String: Any]] {
        Dictionary(grouping: raw.filter { $0.featureID == FeatureUse.countingStartID }, by: \.deviceID).values.compactMap { group in
            guard let row = group.min(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
            return ["device_id": row.deviceID, "device_kind": row.deviceKind, "started_at": StudyExport.iso(row.updatedAt)]
        }.sorted { ($0["device_id"] as? String ?? "") < ($1["device_id"] as? String ?? "") }
    }

    static func restore(_ archive: [String: Any], context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<FeatureUse>())
        var counts = Dictionary(FeatureUse.resolved(existing).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        func device(_ row: [String: Any]) throws -> (String, String) {
            guard let id = row["device_id"] as? String, !id.isEmpty, id.count <= 200, !id.contains("|"),
                  let kind = row["device_kind"] as? String, ["mac", "ipad", "iphone"].contains(kind) else {
                throw StudyActions.Problem.message("A usage count needs its device ID and kind")
            }
            return (id, kind)
        }
        for row in archive["feature_use"] as? [[String: Any]] ?? [] {
            let (id, kind) = try device(row)
            guard let feature = row["feature_id"] as? String, FeatureCatalog(rawValue: feature) != nil,
                  let bucket = row["bucket"] as? String, bucket.range(of: #"^\d{4}-W(0[1-9]|[1-4][0-9]|5[0-3])$"#, options: .regularExpression) != nil,
                  let uid = row["id"] as? String, uid == "\(feature)|\(id)|\(bucket)",
                  let number = row["count"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue == Double(number.intValue), number.intValue >= 0,
                  let date = WebImport.date(row["updated_at"]) else { throw StudyActions.Problem.message("A usage count cannot be read") }
            if let old = counts[uid] {
                if number.intValue > old.count { old.count = number.intValue; old.updatedAt = date }
            } else {
                let value = FeatureUse(uid: uid, featureID: feature, deviceID: id, deviceKind: kind, bucket: bucket, count: number.intValue)
                value.updatedAt = date; context.insert(value); counts[uid] = value
            }
        }
        for row in archive["feature_use_started"] as? [[String: Any]] ?? [] {
            let (id, kind) = try device(row)
            guard let date = WebImport.date(row["started_at"]) else { throw StudyActions.Problem.message("The counting-start date cannot be read") }
            let uid = "\(FeatureUse.countingStartID)|\(id)"
            if let old = counts[uid] { old.updatedAt = min(old.updatedAt, date) }
            else {
                let marker = FeatureUse(uid: uid, featureID: FeatureUse.countingStartID, deviceID: id, deviceKind: kind, bucket: "", count: 0)
                marker.updatedAt = date; context.insert(marker); counts[uid] = marker
            }
        }
    }
}
