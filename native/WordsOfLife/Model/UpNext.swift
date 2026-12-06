import Foundation
import SwiftData

/// Up next (lane reshelving, docs/lanes/reshelving.md › Data safety): works he has put on a hand-made
/// list to read next. One copy per device per work, written only by that device: a change reads every
/// copy of every id in the work's edition set, takes the highest `generation` it has seen, and writes
/// its own copy (under the Work id) with that number + 1. The list is the copy with the highest
/// generation; a tie favours on (a lost removal is one tap to redo). Clocks play no part:
/// `changedAt` is shown and sorted by, never compared to decide. Nothing deletes an entry: removal is a
/// copy with `onList` false. CloudKit-safe: every attribute defaulted, no `.unique`, no relationships.
@Model final class UpNextEntry {
    /// The Work id ("book:institutes", "source:nave"); an older copy may sit under an id that has
    /// since become one of the work's aliases, which callers read with `[work] + aliases`.
    var uid: String = ""
    /// `Device.id` of the one install that writes this copy (never `Device.name`).
    var device: String = ""
    var generation: Int = 0
    var onList: Bool = false
    @Attribute(.allowsCloudEncryption) var title: String = ""
    var changedAt: Date = Date.now

    init(uid: String, device: String, generation: Int, onList: Bool, title: String, changedAt: Date = .now) {
        self.uid = uid; self.device = device; self.generation = generation
        self.onList = onList; self.title = title; self.changedAt = changedAt
    }
}

enum UpNext {
    /// Whether one (generation, on) beats another: the higher generation, on winning a tie.
    nonisolated static func beats(_ a: (generation: Int, on: Bool), _ b: (generation: Int, on: Bool)) -> Bool {
        a.generation != b.generation ? a.generation > b.generation : (a.on && !b.on)
    }

    /// The copy that says whether the work is on the list (nil for none). Among copies equal in
    /// generation and state, the one changed last, then by device, so the shown date is stable.
    static func winner(_ copies: [UpNextEntry]) -> UpNextEntry? {
        copies.max { a, b in
            if beats((b.generation, b.onList), (a.generation, a.onList)) { return true }
            if beats((a.generation, a.onList), (b.generation, b.onList)) { return false }
            return (a.changedAt, a.device) < (b.changedAt, b.device)
        }
    }

    /// On the list: the highest generation says on; a tie favours on; no copies, not on.
    static func isOn(_ copies: [UpNextEntry]) -> Bool { winner(copies)?.onList ?? false }

    /// One copy per (uid, device), its highest generation, on winning a tie: the archive's rows
    /// (two copies of one pair appear after a fresh restore meets CloudKit's originals, as
    /// `FeatureUse.resolved` dedupes).
    static func resolved(_ rows: [UpNextEntry]) -> [UpNextEntry] {
        Dictionary(grouping: rows) { [$0.uid, $0.device] }.values.compactMap(winner)
            .sorted { ($0.uid, $0.device) < ($1.uid, $1.device) }
    }
}

// MARK: The actions (through StudyActions, so change_study and the Library make the same change)

extension StudyActions {
    /// Every copy whose uid is one of `ids` (a work's id and its aliases).
    func upNextCopies(_ ids: [String]) -> [UpNextEntry] {
        let wanted = Set(ids)
        return fetch(UpNextEntry.self).filter { wanted.contains($0.uid) }
    }

    /// Whether a work is on Up next; `ids` is `[workID] + aliases`.
    func isOnUpNext(_ ids: [String]) -> Bool { UpNext.isOn(upNextCopies(ids)) }

    /// Puts a work on Up next: false (and nothing written) when it's on already.
    @discardableResult
    func addToUpNext(_ work: String, copies: [String] = [], title: String, deviceID: String = Device.id) throws -> Bool {
        try setUpNext(work, copies: copies, on: true, title: title, deviceID: deviceID)
    }

    /// Takes a work off Up next: false (and nothing written) unless it's on. Finishing a work calls
    /// this once per work (the Library's Finish, the finishBook op).
    @discardableResult
    func removeFromUpNext(_ work: String, copies: [String] = [], deviceID: String = Device.id) throws -> Bool {
        try setUpNext(work, copies: copies, on: false, title: nil, deviceID: deviceID)
    }

    /// The works on Up next now, each entry grouped by `workID(uid)` (an alias's copy joins its
    /// work), with the winning copy's `changedAt` for sorting.
    func upNextWorks(workID: (String) -> String) -> [String: Date] {
        var works: [String: Date] = [:]
        for (work, copies) in Dictionary(grouping: fetch(UpNextEntry.self), by: { workID($0.uid) }) {
            if let won = UpNext.winner(copies), won.onList { works[work] = won.changedAt }
        }
        return works
    }

    /// This device's copy under the Work id, updated or made, one generation past every copy seen
    /// across the edition set. Never touches another device's copy, never deletes one.
    private func setUpNext(_ work: String, copies: [String], on: Bool, title: String?, deviceID: String) throws -> Bool {
        try requireHistoryNow()
        guard !work.isEmpty else { throw Problem.message("Up next needs the work") }
        guard !deviceID.isEmpty else { throw Problem.message("Up next needs this device's ID") }
        var ids = [work]
        for copy in copies where !copy.isEmpty && !ids.contains(copy) { ids.append(copy) }
        let seen = upNextCopies(ids)
        guard UpNext.isOn(seen) != on else { return false }
        let next = (seen.map(\.generation).max() ?? 0) + 1
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shown = name.isEmpty ? (UpNext.winner(seen.filter { !$0.title.isEmpty })?.title ?? "") : name
        let entry: UpNextEntry
        if let mine = seen.filter({ $0.uid == work && $0.device == deviceID }).max(by: { $0.generation < $1.generation }) {
            entry = mine
        } else {
            entry = UpNextEntry(uid: work, device: deviceID, generation: 0, onList: false, title: "")
            context.insert(entry)
        }
        entry.generation = next
        entry.onList = on
        entry.changedAt = .now
        if !shown.isEmpty, entry.title != shown { entry.title = shown }
        log(on ? "up-next-added" : "up-next-removed", work, shown)
        try context.save()
        return true
    }
}

// MARK: The archive (`up_next`, one row per (uid, device))

@MainActor
enum UpNextArchive {
    static func rows(_ raw: [UpNextEntry]) -> [[String: Any]] {
        UpNext.resolved(raw.filter { !$0.uid.isEmpty && !$0.device.isEmpty }).map {
            ["uid": $0.uid, "device": $0.device, "generation": $0.generation, "on_list": $0.onList,
             "title": $0.title, "changed_at": StudyExport.iso($0.changedAt)]
        }
    }

    /// Insert-only: an archive row becomes a new record only when its generation beats every copy
    /// here for that (uid, device); no record is ever changed, so an import never writes another
    /// device's copy, and a stale archive brings nothing back. Returns how many were added.
    @discardableResult
    static func restore(_ archive: [String: Any], context: ModelContext) throws -> Int {
        guard let given = archive["up_next"] else { return 0 }
        guard let rows = given as? [[String: Any]] else { throw StudyActions.Problem.message("The up_next section is not a record list") }
        var best: [[String]: Int] = [:]
        for entry in try context.fetch(FetchDescriptor<UpNextEntry>()) {
            best[[entry.uid, entry.device]] = max(best[[entry.uid, entry.device]] ?? Int.min, entry.generation)
        }
        var added = 0
        for row in rows {
            guard let uid = row["uid"] as? String, !uid.isEmpty, uid.count <= 500,
                  let device = row["device"] as? String, !device.isEmpty, device.count <= 200,
                  let number = row["generation"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, number.doubleValue == Double(number.intValue), number.intValue >= 0,
                  let flag = row["on_list"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                throw StudyActions.Problem.message("An Up next entry cannot be read")
            }
            let key = [uid, device]
            if let here = best[key], here >= number.intValue { continue }
            let entry = UpNextEntry(uid: uid, device: device, generation: number.intValue, onList: flag.boolValue,
                                    title: row["title"] as? String ?? "", changedAt: WebImport.date(row["changed_at"]) ?? .now)
            context.insert(entry)
            best[key] = number.intValue
            added += 1
        }
        return added
    }
}
