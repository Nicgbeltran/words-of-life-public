import Foundation
import SwiftData

/// Immutable versions, with an identity UID on each highlight. No relationships or unique constraints:
/// two devices may insert the same frozen seed; readers treat its UID as one row.
@Model
final class MeaningVersion {
    var uid: String = ""
    var meaningUID: String = ""
    var baseUID: String? = nil
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var name: String = ""
    var color: String = "gold"
    var style: String = "fill"
    var order: Double = 0
    var removed: Bool = false
    var fromPresetUID: String? = nil
    var createdAt: Date = Date.now
    var device: String = ""

    init(uid: String = UUID().uuidString.lowercased(), meaningUID: String, baseUID: String? = nil, merges: [String] = [],
         name: String, color: String, style: String = "fill", order: Double = 0, removed: Bool = false,
         fromPresetUID: String? = nil, createdAt: Date = .now, device: String = "") {
        self.uid = uid; self.meaningUID = meaningUID; self.baseUID = baseUID
        mergeUIDsJSON = MarkVersions.json(merges)
        self.name = name; self.color = color; self.style = style; self.order = order; self.removed = removed
        self.fromPresetUID = fromPresetUID; self.createdAt = createdAt; self.device = device
    }
    var merges: [String] { (try? JSONDecoder().decode([String].self, from: Data(mergeUIDsJSON.utf8))) ?? [] }
    var archiveRow: [String: Any] {
        ["id": uid, "meaning_id": meaningUID, "base": baseUID ?? NSNull(), "merges": merges,
         "name": name, "color": color, "style": style, "order": order, "removed": removed,
         "from_preset_id": fromPresetUID ?? NSNull(), "created_at": StudyExport.iso(createdAt), "device": device]
    }
}

enum MeaningVersions {
    static func unique(_ versions: [MeaningVersion]) -> [MeaningVersion] {
        Dictionary(versions.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a }).values.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }
    static func heads(_ versions: [MeaningVersion]) -> [MeaningVersion] {
        let rows = unique(versions)
        let named = Set(rows.flatMap { [$0.baseUID].compactMap { $0 } + $0.merges })
        return rows.filter { !named.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }
    static func current(_ versions: [MeaningVersion], includingRemoved: Bool = false) -> [MeaningVersion] {
        Dictionary(grouping: versions, by: \.meaningUID).values.compactMap { heads($0).first }
            .filter { includingRemoved || !$0.removed }.sorted { ($0.order, $0.meaningUID) < ($1.order, $1.meaningUID) }
    }
    static func inForce(_ versions: [MeaningVersion], identity: String, at: Date) -> MeaningVersion? {
        let rows = unique(versions.filter { $0.meaningUID == identity })
        return rows.last { $0.createdAt <= at } ?? rows.first
    }
    static func seeds() -> [MeaningVersion] {
        zip(["holy", "sin", "christ", "promise"], [("Holy", "gold"), ("Sin", "gray"), ("Christ", "red"), ("Promise", "green")])
            .enumerated().map { i, pair in
                MeaningVersion(uid: "meaning/\(pair.0)@1", meaningUID: "meaning/\(pair.0)", name: pair.1.0, color: pair.1.1,
                               order: Double(i), createdAt: Date(timeIntervalSince1970: 946_684_800), device: "")
            }
    }
}

extension StudyActions {
    func meaningVersions() -> [MeaningVersion] { MeaningVersions.unique(fetch(MeaningVersion.self)) }
    func meanings(includingRemoved: Bool = false) -> [MeaningVersion] {
        MeaningVersions.current(meaningVersions(), includingRemoved: includingRemoved)
    }
    /// Called by the selection key or Meanings…, never by launch, a read, or export.
    /// Returns true only when seed rows were actually inserted (so callers don't trigger a full
    /// `model.changed()` redraw on every verse selection once seeded).
    @discardableResult
    func useMeaningKey() throws -> Bool {
        try requireHistoryNow()

        let existing = (try? context.fetchCount(FetchDescriptor<MeaningVersion>())) ?? 0
        guard existing == 0 else { return false }
        if meaningVersions().isEmpty {
            for seed in MeaningVersions.seeds() { context.insert(seed) }
            try context.save()
            return true
        }
        return false
    }
    static func checkMeaning(name: String, color: String, style: String, order: Double) throws {
        guard (1...40).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count),
              DrawingFormat.highlightColors.contains(color), HighlightStyle.all.contains(where: { $0.id == style }), order.isFinite else {
            throw Problem.message("A meaning needs a name of 1–40 characters, a highlight colour and style, and a finite order")
        }
    }
    @discardableResult
    func saveMeaning(identity: String? = nil, name: String, color: String, style: String = "fill", order: Double = 0,
                     removed: Bool = false, fromPresetUID: String? = nil, at: Date = .now) throws -> MeaningVersion {
        try requireHistoryNow()

        try Self.checkMeaning(name: name, color: color, style: style, order: order)
        let identity = identity ?? "meaning/" + UUID().uuidString.lowercased()
        guard identity.hasPrefix("meaning/"), identity.count > 8, PrayerTaskHandoff.validPrayerUID(identity) else {
            throw Problem.message("A meaning identity begins with meaning/ and names one meaning")
        }
        let heads = MeaningVersions.heads(meaningVersions().filter { $0.meaningUID == identity })
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = fromPresetUID ?? heads.first?.fromPresetUID
        if let first = heads.first, heads.count == 1, first.name == name, first.color == color, first.style == style,
           first.order == order, first.removed == removed, first.fromPresetUID == preset { return first }
        let version = MeaningVersion(meaningUID: identity, baseUID: heads.first?.uid, merges: heads.dropFirst().map(\.uid), name: name,
                                     color: color, style: style, order: order, removed: removed, fromPresetUID: preset, createdAt: at, device: device)
        context.insert(version)
        log("meaning-changed", identity, name)
        try context.save()
        return version
    }
    func shownMeaning(_ mark: Mark, meanings: [MeaningVersion]? = nil, versions: [MarkVersion]? = nil) -> MeaningVersion? {
        let versions = versions ?? fetch(MarkVersion.self)
        let head = MarkVersions.heads(versions.filter { $0.markUID == mark.uid }).first
        let state = head.map { MarkVersions.meaningState($0, in: versions) }
        guard let identity = head == nil ? mark.meaningUID : state?.uid else { return nil }
        return MeaningVersions.inForce(meanings ?? meaningVersions(), identity: identity, at: state?.at ?? .distantPast)
    }
    /// A meaning answer changes no colour, style, or old snapshot. It also records Undo in the usual way.
    func assignMeaning(_ mark: Mark, identity: String?, at: Date = .now) throws {
        try requireHistoryNow()

        let before = MarkSnapshot(mark)
        mark.meaningUID = identity; mark.updatedAt = at
        _ = record(before: [before], after: [MarkSnapshot(mark)])
        recordVersion(mark, before: before, removed: nil, at: at)
        try context.save()
    }
    /// All preset UIDs that have been reviewed, in a single predicated pass (no per-preset HistoryEvent scan).
    func reviewedPresetUIDs() -> Set<String> {
        var ids = Set(meaningVersions().compactMap(\.fromPresetUID))
        let prefix = "preset/"
        for ev in fetch(HistoryEvent.self, #Predicate { $0.kind == "meaning-review-answer" }) {
            if ev.itemUID.hasPrefix(prefix) { ids.insert(String(ev.itemUID.dropFirst(prefix.count))) }
        }
        return ids
    }
    func presetWasReviewed(_ uid: String) -> Bool {
        if meaningVersions().contains(where: { $0.fromPresetUID == uid }) { return true }
        let target = "preset/" + uid
        return !fetch(HistoryEvent.self, #Predicate { $0.kind == "meaning-review-answer" && $0.itemUID == target }).isEmpty
    }
    func foldedMeaning(for preset: String) -> MeaningVersion? {
        let target = "preset/" + preset
        let answer = fetch(HistoryEvent.self, #Predicate { $0.kind == "meaning-review-answer" && $0.itemUID == target })
            .max { ($0.at, $0.uid) < ($1.at, $1.uid) }
        if let answer, let row = (try? JSONSerialization.jsonObject(with: Data(answer.detail.utf8))) as? [String: Any] {
            guard let identity = row["meaning"] as? String else { return nil }
            return meanings(includingRemoved: true).first { $0.meaningUID == identity }
        }
        return meanings(includingRemoved: true).first { $0.fromPresetUID == preset }
    }
    func paletteMatches(_ palette: String, mark: Mark) -> Bool {
        if mark.presetPalette == palette { return true }
        let presetIDs = Set(presets().filter { $0.palette == palette }.map(\.uid))
        return presetIDs.contains { foldedMeaning(for: $0)?.meaningUID == mark.meaningUID && mark.meaningUID != nil }
    }

    struct MeaningReviewGroup: Identifiable {
        var id: String
        var label: String
        var color: String
        var style: String
        var presetUID: String?
        var marks: [Mark]
        var revisiting = false
        var samples: [String] { Array(marks.prefix(3).map { $0.anchor.reference + " · " + $0.quote }) }
    }
    func meaningReviewGroups(revisit: Bool = false) -> [MeaningReviewGroup] {
        let answered = Set(fetch(HistoryEvent.self).filter { $0.kind == "meaning-review-answer" }.flatMap { event -> [String] in
            let row = (try? JSONSerialization.jsonObject(with: Data(event.detail.utf8))) as? [String: Any]
            return row?["marks"] as? [String] ?? []
        })
        let marks = liveMarks().filter { revisit || $0.meaningUID == nil && !answered.contains($0.uid) }
        return Dictionary(grouping: marks, by: { $0.presetUID.map { "preset/" + $0 } ?? "colour/" + $0.color }).compactMap { id, rows in
            guard let m = rows.sorted(by: { $0.uid < $1.uid }).first else { return nil }
            return MeaningReviewGroup(id: id, label: m.presetUID == nil ? m.color.capitalized : m.presetName,
                                      color: m.color, style: m.style, presetUID: m.presetUID, marks: rows.sorted { $0.uid < $1.uid }, revisiting: revisit)
        }.sorted { $0.id < $1.id }
    }
    var meaningReviewWasOffered: Bool { fetch(HistoryEvent.self).contains { $0.kind == "meaning-review-offered" } }
    func offerMeaningReview() throws {
        try requireHistoryNow()

        guard !meaningReviewWasOffered else { return }
        log("meaning-review-offered", "meaning-review", "1")
        try context.save()
    }
    func answerMeaningReview(_ group: MeaningReviewGroup, identity: String?, at: Date = .now) throws {
        try requireHistoryNow()

        // Validate every receipt before changing marks. A single answer is kept as bounded chunks;
        // their common prefix and date also make concurrent answer tie-breaking consistent.
        let ids = Set(group.marks.map(\.uid))
        func encode(_ ids: [String]) throws -> String {
            let answer: [String: Any] = ["meaning": identity ?? NSNull(), "marks": ids]
            return String(data: try JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys]), encoding: .utf8)!
        }
        var details: [String] = [], chunk: [String] = []
        for uid in ids.sorted() {
            let trial = try encode(chunk + [uid])
            if trial.count > StudyRetainedContext.detailLimit {
                guard !chunk.isEmpty else { throw Problem.message("A review target is too long to retain") }
                details.append(try encode(chunk)); chunk = [uid]
                guard try encode(chunk).count <= StudyRetainedContext.detailLimit else { throw Problem.message("A review target is too long to retain") }
            } else { chunk.append(uid) }
        }
        details.append(try encode(chunk))
        // Re-read live rows: a question may have stayed open while another device removed a mark.
        for mark in liveMarks() where ids.contains(mark.uid) && (group.revisiting || mark.meaningUID == nil) {
            try assignMeaning(mark, identity: identity, at: at)
        }
        let answerUID = UUID().uuidString.lowercased()
        for (index, detail) in details.enumerated() {
            let event = HistoryEvent(kind: "meaning-review-answer", itemUID: group.id, detail: detail, device: device)
            event.uid = answerUID + String(format: "/%06d", index)
            event.at = at; context.insert(event)
        }
        try context.save()
    }
}
