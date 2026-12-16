import CryptoKit
import Foundation
import SwiftData

// Highlights kept when removed (lane N2, docs/lanes/n2-writing-pieces.md › "Highlights kept when
// removed"; the kept-versions convention). A highlight is never deleted again: removing it sets
// `Mark.removedAt` and writes a `removed` version; Undo clears it with another version. Every change
// is a `MarkVersion` row naming the version it came from, never changed once saved. The `Mark` row is
// the fast current view the reader queries, rebuilt from the newest head after each import (the
// identity-row pattern), and `builtFrom` (the hash of the snapshot it was last set from) shows a
// change an older build made to it, which is adopted as a version before anything else.

/// A highlight as it was at one change (never changed once saved).
@Model
final class MarkVersion {
    #Index<MarkVersion>([\.uid], [\.markUID])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    /// The highlight.
    var markUID: String = ""
    /// The version it was made from (nil: the first).
    var baseUID: String?
    /// Other heads it settles.
    var mergeUIDsJSON: String = "[]"
    /// A fragment left by erasing part of a highlight: the highlight it was cut from.
    var sourceMarkUID: String?
    /// `MarkSnapshot` as JSON: anchor, colour, style, preset, notebook, note, role, dates.
    @Attribute(.allowsCloudEncryption) var snapshot: String = ""
    /// This version is the highlight removed.
    var removed: Bool = false
    /// Made from a change an older build wrote to the `Mark` row (`StudyActions.reconcileMarks`).
    var adopted: Bool = false
    var createdAt: Date = Date.now
    var device: String = ""
    /// Original meaning assignment, retained when Undo restores it; outside the immutable snapshot.
    var meaningAssignedAt: Date? = nil
    /// Undo's prior meaning-bearing version; resolves its epoch even if older history arrives later.
    var meaningSourceUID: String? = nil

    init(uid: String = UUID().uuidString.lowercased(), markUID: String, baseUID: String?, merges: [String], sourceMarkUID: String? = nil,
         snapshot: String, removed: Bool, adopted: Bool = false, createdAt: Date = .now, device: String, meaningAssignedAt: Date? = nil, meaningSourceUID: String? = nil) {
        self.uid = uid
        self.markUID = markUID
        self.baseUID = baseUID
        self.mergeUIDsJSON = MarkVersions.json(merges)
        self.sourceMarkUID = sourceMarkUID
        self.snapshot = snapshot
        self.removed = removed
        self.adopted = adopted
        self.createdAt = createdAt
        self.device = device
        self.meaningAssignedAt = meaningAssignedAt
        self.meaningSourceUID = meaningSourceUID
    }

    var merges: [String] { (try? JSONDecoder().decode([String].self, from: Data(mergeUIDsJSON.utf8))) ?? [] }
}

enum MarkVersions {
    static func json(_ ids: [String]) -> String {
        (try? JSONEncoder().encode(ids)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// A snapshot's canonical JSON: sorted keys, dates to the millisecond, so two devices holding
    /// the same mark write the same text (and so the same hash).
    static func canonical(_ s: MarkSnapshot) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, coder in
            var c = coder.singleValueContainer()
            try c.encode((date.timeIntervalSince1970 * 1000).rounded())
        }
        return (try? encoder.encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func snapshot(_ json: String) -> MarkSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { coder in
            Date(timeIntervalSince1970: try coder.singleValueContainer().decode(Double.self) / 1000)
        }
        return try? decoder.decode(MarkSnapshot.self, from: Data(json.utf8))
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The versions no other version names (as its base or among its merges), newest first by
    /// `createdAt`, then `uid`; duplicate rows of one uid read as one.
    static func heads(_ versions: [MarkVersion]) -> [MarkVersion] {
        var byUID: [String: MarkVersion] = [:]
        for v in versions where byUID[v.uid] == nil { byUID[v.uid] = v }
        let named = Set(byUID.values.flatMap { [$0.baseUID].compactMap { $0 } + $0.merges })
        return byUID.values.filter { !named.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }

    struct MeaningState {
        var known = false
        var uid: String? = nil
        var at: Date? = nil
        /// A same-mark version that resolves this assignment, including ancestry still in flight.
        var sourceUID: String? = nil
        var complete = false
    }

    /// A missing field is a no-op on meanings. Resolve it from causal-maximal explicit states,
    /// including Just colour, never from the identity row. Return identity and epoch together.
    static func meaningState(_ version: MarkVersion, in versions: [MarkVersion], seen: Set<String> = [], includeConcurrent: Bool = true) -> MeaningState {
        guard !seen.contains(version.uid), let snap = snapshot(version.snapshot) else { return MeaningState() }
        let seen = seen.union([version.uid])
        let byUID = Dictionary(versions.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        func parents(_ v: MarkVersion) -> [MarkVersion] {
            ([v.baseUID].compactMap { $0 } + v.merges).compactMap { byUID[$0] }.filter { $0.markUID == v.markUID }
        }
        func ancestors(_ v: MarkVersion, visited: Set<String> = []) -> Set<String> {
            guard !visited.contains(v.uid) else { return [] }
            let visited = visited.union([v.uid]), prior = parents(v)
            return Set(prior.map(\.uid)).union(prior.reduce(into: Set<String>()) { $0.formUnion(ancestors($1, visited: visited)) })
        }
        var result = MeaningState()
        if snap.meaningKnown {
            guard let identity = snap.meaningUID else { return MeaningState(known: true, sourceUID: version.uid, complete: true) }
            if let uid = version.meaningSourceUID, let source = byUID[uid], source.markUID == version.markUID {
                let prior = meaningState(source, in: versions, seen: seen)
                if prior.known, prior.uid == identity { return prior }
            }
            if let at = version.meaningAssignedAt {
                return MeaningState(known: true, uid: identity, at: at, sourceUID: version.uid, complete: true)
            }
            for parent in parents(version) {
                let prior = meaningState(parent, in: versions, seen: seen, includeConcurrent: false)
                if prior.known, prior.uid == identity { return prior }
            }
            result = MeaningState(known: true, uid: identity, at: version.createdAt, sourceUID: version.uid,
                                  complete: hasMeaningHistory(version, in: versions))
        } else if !includeConcurrent {
            // Once a known assignment is selected, its older epoch follows only its ancestry.
            // Later siblings must not retroactively become part of that earlier causal view.
            for parent in parents(version) {
                let prior = meaningState(parent, in: versions, seen: seen, includeConcurrent: false)
                if prior.known { return prior }
            }
        } else {
            let candidates = byUID.values.filter {
                $0.markUID == version.markUID && !seen.contains($0.uid)
                    && snapshot($0.snapshot)?.meaningKnown == true && !ancestors($0).contains(version.uid)
            }
            let superseded = candidates.reduce(into: Set<String>()) { $0.formUnion(ancestors($1)) }
            if let chosen = candidates.filter({ !superseded.contains($0.uid) }).max(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }) {
                return meaningState(chosen, in: versions, seen: seen)
            }
        }
        if let source = version.sourceMarkUID {
            let bounded = versions.filter { $0.markUID != source || $0.createdAt <= version.createdAt }
            if let head = heads(bounded.filter { $0.markUID == source }).first {
                var prior = meaningState(head, in: bounded, seen: seen)
                if prior.known, !result.known || prior.uid == result.uid {
                    // Retain this fragment's bounded source lineage, not a direct cross-mark link.
                    prior.sourceUID = version.uid
                    return prior
                }
            }
        }
        return result
    }

    static func resolved(_ version: MarkVersion, in versions: [MarkVersion]) -> MarkSnapshot? {
        guard var snap = snapshot(version.snapshot) else { return nil }
        if !snap.meaningKnown {
            let state = meaningState(version, in: versions)
            snap.meaningUID = state.uid; snap.meaningKnown = state.known
        }
        return snap
    }

    static func meaningAssignedAt(mark: Mark, versions: [MarkVersion]) -> Date? {
        guard let identity = mark.meaningUID, let head = heads(versions.filter { $0.markUID == mark.uid }).first else { return nil }
        let state = meaningState(head, in: versions)
        return state.known && state.uid == identity ? state.at : nil
    }

    /// Undo's saved before state must belong to the action's own causal history, not an equal
    /// assignment on another branch or in another Holy -> Just colour -> Holy epoch.
    static func restoredMeaningVersion(_ before: MarkSnapshot, after: MarkSnapshot?, versions: [MarkVersion]) -> MarkVersion? {
        guard let identity = before.meaningUID else { return nil }
        let own = versions.filter { $0.markUID == before.uid }
        func content(_ value: MarkSnapshot) -> String {
            var value = value; value.notebookUID = nil; value.noteUID = nil
            return canonical(value)
        }
        let afterText = after.map(content)
        let start = own.filter { snapshot($0.snapshot).map(content) == afterText }.max { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
            ?? heads(own).first
        guard let start else { return nil }
        let byUID = Dictionary(own.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var queue = [start], visited = Set<String>(), fallback: MarkVersion?
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard visited.insert(next.uid).inserted else { continue }
            let state = meaningState(next, in: versions)
            if state.known, state.uid == identity {
                if let snap = snapshot(next.snapshot), content(snap) == content(before) { return next }
                if fallback == nil { fallback = next }
            }
            queue += ([next.baseUID].compactMap { $0 } + next.merges).compactMap { byUID[$0] }
        }
        return fallback
    }

    /// Do not freeze an inferred epoch while an older, pre-provenance parent is still in flight.
    /// A saved epoch is already sufficient; no mutation of earlier versions is needed on arrival.
    static func hasMeaningHistory(_ version: MarkVersion, in versions: [MarkVersion], seen: Set<String> = []) -> Bool {
        if version.meaningAssignedAt != nil { return true }
        guard !seen.contains(version.uid) else { return false }
        let seen = seen.union([version.uid])
        if let uid = version.meaningSourceUID {
            guard let source = versions.first(where: { $0.uid == uid && $0.markUID == version.markUID }) else { return false }
            return hasMeaningHistory(source, in: versions, seen: seen)
        }
        for uid in [version.baseUID].compactMap({ $0 }) + version.merges {
            guard let parent = versions.first(where: { $0.uid == uid && $0.markUID == version.markUID }),
                  hasMeaningHistory(parent, in: versions, seen: seen) else { return false }
        }
        if let source = version.sourceMarkUID {
            let bounded = versions.filter { $0.markUID != source || $0.createdAt <= version.createdAt }
            guard let parent = heads(bounded.filter { $0.markUID == source }).first,
                  hasMeaningHistory(parent, in: bounded, seen: seen) else { return false }
        }
        return true
    }

    static func matchesBuilt(_ mark: Mark, hash: String) -> Bool {
        let snap = MarkSnapshot(mark)
        if self.hash(canonical(snap)) == hash { return true }
        var legacy = snap; legacy.meaningKnown = false
        return self.hash(canonical(legacy)) == hash
    }

    /// What a highlight is now: the newest head's fields, and removed when any head removes it and
    /// the newest isn't an explicit restore (a version off a removed one). So a removal on one device
    /// and a change of any kind (colour, style, meaning) made on another before it heard of it leave
    /// the highlight removed, with that change kept in its fields; only a restore brings it back.
    static func current(_ versions: [MarkVersion]) -> (snapshot: String, removed: Bool, at: Date)? {
        let heads = heads(versions)
        guard let newest = heads.first else { return nil }
        guard !newest.removed, let removal = heads.first(where: \.removed) else { return (newest.snapshot, newest.removed, newest.createdAt) }
        let byUID = Dictionary(versions.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let restores = newest.baseUID.flatMap { byUID[$0] }?.removed ?? false
        return restores ? (newest.snapshot, false, newest.createdAt) : (newest.snapshot, true, removal.createdAt)
    }
}

extension Mark {
    /// The hash a row is set from: what `builtFrom` holds after N2 writes it.
    var snapshotHash: String { MarkVersions.hash(MarkVersions.canonical(MarkSnapshot(self))) }
}

extension StudyActions {
    // MARK: The one reader for highlights shown

    /// Highlights shown (not removed). Every reader of "the highlights" goes through here; a bare
    /// `Mark` fetch is refused by tests/test_native_source.py outside this file, the archive and
    /// the importer (lane N2).
    func liveMarks(_ predicate: Predicate<Mark>? = nil) -> [Mark] {
        if let predicate { return fetch(Mark.self, predicate).filter { $0.removedAt == nil } }
        return LeafMigrationCache.of(context).liveMarks(in: context) {
            fetch(Mark.self, #Predicate { $0.removedAt == nil })
        }
    }

    /// Every highlight row, removed ones too: Undo, the versions and the archive.
    func allMarkRows(_ predicate: Predicate<Mark>? = nil) -> [Mark] {
        fetch(Mark.self, predicate)
    }

    /// A highlight row by uid, removed or not.
    func markRow(_ uid: String) -> Mark? {
        fetch(Mark.self, #Predicate { $0.uid == uid }).first
    }

    func markVersions(of markUID: String) -> [MarkVersion] {
        fetch(MarkVersion.self, #Predicate { $0.markUID == markUID })
    }

    // MARK: Writing versions

    /// Changes a highlight's fields and keeps the change as a version (every change to a field the
    /// snapshot holds does: an unversioned one was undone by the next import's reconcile).
    func changeMark(_ mark: Mark, _ change: (Mark) -> Void) throws {
        try requireHistoryNow()

        let before = MarkSnapshot(mark)
        change(mark)
        guard MarkVersions.canonical(MarkSnapshot(mark)) != MarkVersions.canonical(before) else { return }
        recordVersion(mark, before: before)
    }

    /// A new version of `mark` as it is now (`removed`: it was just removed). `before`: the mark as
    /// it was, versioned first (content-addressed, so every device makes the same first version) when
    /// the mark has none yet (made before N2). The row's `builtFrom` follows.
    /// `removed`: nil copies the mark's own state (a change to a removed highlight stays removed).
    /// The new version's base is the version the row was built from (what this edit saw), so a
    /// version another device made that hasn't reached the row yet (a removal) stays a head and isn't
    /// taken over by an ordinary edit (Codex's review). `restoring`: an explicit restore, which takes
    /// over every head, a removal among them.
    func recordVersion(_ mark: Mark, before: MarkSnapshot? = nil, removed: Bool? = nil, cutFrom: String? = nil, restoring: Bool = false, at: Date? = nil, meaningAssignedAt: Date? = nil, meaningSourceUID: String? = nil, meaningKnown: Bool = true) {
        let versions = markVersions(of: mark.uid)
        var heads = MarkVersions.heads(versions)
        if heads.isEmpty, let before {
            let text = MarkVersions.canonical(before)
            let first = MarkVersion(uid: MarkVersions.hash("first|" + mark.uid + "|" + text), markUID: mark.uid, baseUID: nil, merges: [],
                                    snapshot: text, removed: false, createdAt: before.updatedAt, device: "")
            context.insert(first)
            heads = [first]
        }
        let date = at ?? .now
        var snapshot = MarkSnapshot(mark)
        snapshot.meaningKnown = meaningKnown
        let text = MarkVersions.canonical(snapshot)
        let headUIDs = Set(heads.map(\.uid))
        let observed = restoring ? nil : mark.builtFrom.flatMap { built in
            // Same fields and the same removed-or-shown state as the row (a removal copies its
            // base's fields, so fields alone would take another device's removal for what was seen).
            versions.filter { version in
                guard version.removed == (mark.removedAt != nil) else { return false }
                if MarkVersions.hash(version.snapshot) == built { return true }
                // A legacy version has no meaning field, while its identity row's marker can
                // include the resolved meaning. Use what this edit saw only to match that marker;
                // semantic provenance below still comes from the immutable version graph.
                guard var snapshot = MarkVersions.snapshot(version.snapshot), !snapshot.meaningKnown else { return false }
                snapshot.meaningKnown = true
                snapshot.meaningUID = (before ?? MarkSnapshot(mark)).meaningUID
                return MarkVersions.hash(MarkVersions.canonical(snapshot)) == built
            }
                .max { (headUIDs.contains($0.uid) ? 1 : 0, $0.createdAt, $0.uid) < (headUIDs.contains($1.uid) ? 1 : 0, $1.createdAt, $1.uid) }
        }
        // Without the version it saw, an ordinary edit builds on what shows, never on a removal: it
        // takes over only heads that aren't removals, so a removal stays a head and still wins
        // (Codex's second review). Only a restore takes over every head.
        let base: MarkVersion?, merges: [String]
        if let observed {
            (base, merges) = (observed, [])
        } else if restoring {
            (base, merges) = (heads.first, heads.dropFirst().map(\.uid))
        } else {
            let shown = heads.filter { !$0.removed }
            base = shown.first ?? versions.filter { !$0.removed }.max { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
            merges = shown.dropFirst().map(\.uid)
        }
        var assignment = meaningAssignedAt
        var meaningSource = meaningSourceUID
        if let identity = mark.meaningUID, assignment == nil, meaningSource == nil {
            let own = markVersions(of: mark.uid)
            let graph = cutFrom != nil || own.contains(where: { $0.sourceMarkUID != nil }) ? fetch(MarkVersion.self) : own
            var continuing = false
            if let head = base {
                let previous = MarkVersions.meaningState(head, in: graph)
                continuing = previous.known ? previous.uid == identity : before?.meaningUID == identity
                if continuing {
                    // An unknown head can select an incomplete sibling. Validate the selected
                    // assignment's lineage, never the unrelated head's otherwise complete history.
                    if previous.complete { assignment = previous.at }
                    else { meaningSource = previous.sourceUID ?? head.uid }
                }
            }
            if assignment == nil, meaningSource == nil, let source = cutFrom {
                continuing = true
                let bounded = graph.filter { $0.markUID != source || $0.createdAt <= date }
                if let head = MarkVersions.heads(bounded.filter { $0.markUID == source }).first {
                    let previous = MarkVersions.meaningState(head, in: bounded)
                    if previous.uid == identity, previous.complete { assignment = previous.at }
                }
            }
            if assignment == nil, !continuing { assignment = date }
        }
        context.insert(MarkVersion(markUID: mark.uid, baseUID: base?.uid, merges: merges, sourceMarkUID: cutFrom,
                                   snapshot: text, removed: removed ?? (mark.removedAt != nil), createdAt: date, device: device,
                                   meaningAssignedAt: assignment, meaningSourceUID: meaningSource))
        mark.builtFrom = MarkVersions.hash(text)
    }

    // MARK: Highlights an older build deletes

    /// Gives every highlight a first version (content-addressed, so every device makes the same one),
    /// so one an older build deletes outright still has its versions, which sync, go out with the
    /// archive and can bring it back (`orphanMarks`, Claude's restoreHighlight). Adopting an older
    /// build's delete as a removal from persistent history isn't built (decision on lane N2).
    @discardableResult
    func ensureFirstVersions(save: Bool = true) throws -> Int {
        if historyMutation != nil { return try maintenance.ensureFirstVersions(save: save) }
        let versioned = Set(fetch(MarkVersion.self).map(\.markUID))
        var made = 0
        for mark in fetch(Mark.self) where !versioned.contains(mark.uid) {
            var snapshot = MarkSnapshot(mark)
            // No local versions and no meaning is legacy/partial history, not a Just colour
            // answer. N5's actual choices already have versions, possibly still in flight.
            if snapshot.meaningUID == nil { snapshot.meaningKnown = false }
            let text = MarkVersions.canonical(snapshot)
            context.insert(MarkVersion(uid: MarkVersions.hash("first|" + mark.uid + "|" + text), markUID: mark.uid, baseUID: nil, merges: [],
                                       snapshot: text, removed: mark.removedAt != nil, createdAt: mark.updatedAt, device: ""))
            mark.builtFrom = mark.snapshotHash
            made += 1
        }
        if made > 0, save { try context.save() }
        return made
    }

    /// Highlights whose versions are here and whose row isn't (an older build deleted it, or the row
    /// hasn't arrived yet): what each was at its newest version, and when.
    func orphanMarks() -> [(snapshot: MarkSnapshot, at: Date, heads: [String])] {
        let rows = Set(fetch(Mark.self).map(\.uid))
        let versions = fetch(MarkVersion.self)
        return Dictionary(grouping: versions.filter { !rows.contains($0.markUID) }, by: \.markUID).values
            .compactMap { own in
                guard let now = MarkVersions.current(own), let newest = MarkVersions.heads(own).first,
                      let snapshot = MarkVersions.resolved(newest, in: versions) else { return nil }
                return (snapshot, now.at, MarkVersions.heads(own).map(\.uid))
            }
            .sorted { ($0.at, $0.snapshot.uid) < ($1.at, $1.snapshot.uid) }
    }

    /// The removal an archive gives a highlight an older build deleted (never saved in the study,
    /// where the row may yet arrive): the same on every export, so a restored study exports the same.
    static func deletion(of uid: String, snapshot: MarkSnapshot, at: Date, heads: [String]) -> MarkVersion {
        MarkVersion(uid: MarkVersions.hash("deleted|" + uid + "|" + heads.sorted().joined(separator: ",")), markUID: uid, baseUID: heads.first,
                    merges: Array(heads.dropFirst()), snapshot: MarkVersions.canonical(snapshot), removed: true, adopted: true, createdAt: at, device: "")
    }

    /// Brings back a highlight whose row an older build deleted, as itself, from its newest version.
    func restoreOrphan(_ uid: String) throws -> Mark? {
        try requireHistoryNow()

        guard let found = orphanMarks().first(where: { $0.snapshot.uid == uid }) else { return nil }
        let mark = found.snapshot.make()
        mark.removedAt = nil
        context.insert(mark)
        recordVersion(mark, removed: nil, restoring: true, meaningKnown: found.snapshot.meaningKnown)
        try context.save()
        return mark
    }

    // MARK: Kept in step (the identity-row pattern)

    /// After each CloudKit import and archive import: a change an older build made to a row (its
    /// fields no longer match `builtFrom`) becomes an adopted version first, then each row is set from
    /// its newest head (removed or not). Rows made before N2 (no `builtFrom`) are never adopted.
    /// Returns how many rows changed. Clocks decide nothing: an adopted version's uid is a hash of the
    /// mark and the snapshot, so two devices adopting the same change make one row.
    /// `save`: false inside a transaction that saves (the archive import), so a failure rolls it all back.
    @discardableResult
    func reconcileMarks(save: Bool = true) throws -> Int {
        if historyMutation != nil { return try maintenance.reconcileMarks(save: save) }
        var changed = 0
        let versions = fetch(MarkVersion.self)
        guard !versions.isEmpty else { return 0 }
        let byMark = Dictionary(grouping: versions, by: \.markUID)
        for mark in fetch(Mark.self) {
            var own = byMark[mark.uid] ?? []
            guard !own.isEmpty else { continue }
            if let built = mark.builtFrom, !MarkVersions.matchesBuilt(mark, hash: built) {
                let heads = MarkVersions.heads(own)
                // An unversioned edit from an older build carries no new meaning intent.
                // The newly adopted snapshot leaves that field unknown; its graph supplies it.
                var snapshot = MarkSnapshot(mark); snapshot.meaningKnown = false
                let text = MarkVersions.canonical(snapshot)
                let adopted = MarkVersion(uid: MarkVersions.hash("adopted|" + mark.uid + "|" + text + "|" + heads.map(\.uid).sorted().joined(separator: ",")),
                                          markUID: mark.uid, baseUID: heads.first?.uid, merges: heads.dropFirst().map(\.uid),
                                          snapshot: text, removed: mark.removedAt != nil, adopted: true, createdAt: mark.updatedAt, device: "")
                if !own.contains(where: { $0.uid == adopted.uid }) {
                    context.insert(adopted)
                    own.append(adopted)
                }
                // The adopted snapshot has an unknown meaning, but this cache still describes
                // the row as read. Keep its hash current even if resolution changes no fields.
                mark.builtFrom = mark.snapshotHash
                changed += 1
            }
            guard let now = MarkVersions.current(own), let newest = MarkVersions.heads(own).first,
                  var snap = MarkVersions.resolved(newest, in: versions + own) else { continue }
            if !snap.meaningKnown { snap.meaningKnown = true; snap.meaningUID = nil }
            let text = MarkVersions.canonical(snap)
            let removedNow = mark.removedAt != nil
            // A row with versions and no marker (made before N2, or from an older archive) that
            // already matches: its marker is set, so a later change to it is adopted, not undone.
            if mark.builtFrom == nil, MarkVersions.canonical(MarkSnapshot(mark)) == text, removedNow == now.removed {
                mark.builtFrom = MarkVersions.hash(text)
                changed += 1
                continue
            }
            if MarkVersions.canonical(MarkSnapshot(mark)) != text || removedNow != now.removed {
                snap.apply(to: mark)
                mark.removedAt = now.removed ? (mark.removedAt ?? now.at) : nil
                mark.builtFrom = mark.snapshotHash
                changed += 1
            }
        }
        if changed > 0, save { try context.save() }
        return changed
    }

    /// Predicate-filtered Mark rows for a specific set of UIDs (removed ones included, for Undo).
    func marksByUIDs(_ ids: Set<String>) -> [Mark] {
        let idList = Array(ids)
        guard !idList.isEmpty else { return [] }
        return fetch(Mark.self, #Predicate { idList.contains($0.uid) })
    }
}
