import Foundation
import SwiftData

/// These history rows are retained study metadata, not disposable audit entries. Backups need
/// the same immutable IDs, words and timestamps to recover source links, names and preparation.
@MainActor
enum StudyRetainedContext {
    static let detailLimit = 100_000
    static let kinds: Set<String> = ["prayer-kept-separate", "prayer-person-name-prior", "sunday-prepared", "meaning-review-offered", "meaning-review-answer", "history-field", "history-bring-back", "history-undo", "history-op"]

    static func exportRows(_ events: [HistoryEvent]) -> [String: Any] {
        let retained = Dictionary(events.filter { kinds.contains($0.kind) }.map { ($0.uid, $0) },
                                  uniquingKeysWith: { first, _ in first }).values
        return ["version": 1, "events": retained.sorted { ($0.at, $0.uid) < ($1.at, $1.uid) }.map {
            ["id": $0.uid, "kind": $0.kind, "item_id": $0.itemUID, "detail": $0.detail,
             "device": $0.device, "created_at": StudyExport.iso($0.at)] as [String: Any]
        }]
    }

    struct ImportResult {
        var added = 0
        var problems: [String] = []
    }

    static func importRows(_ section: [String: Any], context: ModelContext) throws -> ImportResult {
        guard !section.isEmpty else { return ImportResult() } // Older archives have no section.
        guard section["version"] as? Int == 1, let rows = section["events"] as? [[String: Any]] else {
            return ImportResult(problems: ["The retained study context couldn't be read; its metadata was left out"])
        }
        var have = Dictionary(try context.fetch(FetchDescriptor<HistoryEvent>()).map { ($0.uid, $0) },
                              uniquingKeysWith: { first, _ in first })
        var result = ImportResult()
        for row in rows {
            guard let uid = row["id"] as? String, PrayerTaskHandoff.validPrayerUID(uid),
                  let kind = row["kind"] as? String, kinds.contains(kind),
                  let item = row["item_id"] as? String, PrayerTaskHandoff.validPrayerUID(item),
                  let detail = row["detail"] as? String, detail.count <= detailLimit,
                  let device = row["device"] as? String, device.count <= 1000,
                  let at = WebImport.date(row["created_at"]), valid(kind: kind, item: item, detail: detail) else {
                result.problems.append("A retained study context row was invalid and was left out")
                continue
            }
            if let saved = have[uid] {
                if saved.kind != kind || saved.itemUID != item || saved.detail != detail || saved.device != device
                    || abs(saved.at.timeIntervalSince(at)) >= 0.001 {
                    result.problems.append("A retained study context ID already has different metadata; the saved row was kept")
                }
                continue
            }
            let event = HistoryEvent(kind: kind, itemUID: item, detail: detail, device: device)
            event.uid = uid; event.at = at
            context.insert(event); have[uid] = event; result.added += 1
        }
        return result
    }

    private static func valid(kind: String, item: String, detail: String) -> Bool {
        switch kind {
        case "history-field":
            guard let state = try? JSONDecoder().decode(History.FieldState.self, from: Data(detail.utf8)) else { return false }
            return ["place", "leaf", "link", "note", "ink", "attachment"].contains(state.family) && state.values.count <= 30
        case "history-bring-back":
            guard let row = (try? JSONSerialization.jsonObject(with: Data(detail.utf8))) as? [String: Any] else { return false }
            return row["place"] is String && row["changes"] is [[String: Any]]
        case "history-op": return (try? JSONSerialization.jsonObject(with: Data(detail.utf8))) is [String: Any]
        case "history-undo": return detail.isEmpty
        case "prayer-person-name-prior":
            return PrayerRoute.personUID(item) != nil && PrayerRoute.name(detail) != nil
        case "prayer-kept-separate":
            guard let source = try? JSONDecoder().decode(PrayerDetachedSource.self, from: Data(detail.utf8)) else { return false }
            return PrayerTaskHandoff.validPrayerUID(source.noteUID) && source.sourceWords.count <= 100_000
        case "sunday-prepared":
            return item.hasPrefix("sunday-preparation/") && (try? StudyActions.checkPrayerDay(detail)) != nil
        case "meaning-review-offered": return item == "meaning-review" && detail == "1"
        case "meaning-review-answer":
            guard item.hasPrefix("colour/") || item.hasPrefix("preset/"),
                  let row = (try? JSONSerialization.jsonObject(with: Data(detail.utf8))) as? [String: Any] else { return false }
            return row["meaning"] is NSNull || (row["meaning"] as? String)?.hasPrefix("meaning/") == true
        default: return false
        }
    }
}
