import Foundation
import SwiftData

struct HistoryTarget: Identifiable, Equatable, Sendable {
    var kind: String
    var item: String
    var id: String { kind + "/" + item }
}

extension StudyActions {
    func saveHistory() throws {
        try requireHistoryNow()

        #if DEBUG
        if Self.failSaves { throw SaveFailed(reason: "The test's history save failed") }
        #endif
        try context.save()
    }

    @discardableResult
    func bringBackNote(_ uid: String, version: String, saving: Bool = true) throws -> NoteRevision {
        try requireHistoryNow()

        guard let note = try resolvedNote(uid), let selected = revisions(of: uid).first(where: { $0.uid == version }) else {
            throw Problem.message("That earlier note version is not here")
        }
        guard note.deletedAt == nil else { throw Problem.message("Note is in Trash. Restore it first.") }
        let heads = heads(of: uid)
        guard let current = heads.first else { throw Problem.message("The current note has not arrived") }
        do {
            let revision = try edit(note, from: current, body: selected.body, resolving: heads.dropFirst().map(\.uid), saving: false, alwaysNew: true)
            if saving { try saveHistory() }
            return revision
        } catch { context.rollback(); throw error }
    }
    @discardableResult
    func bringBackHighlight(_ uid: String, version: String, restoringRemoved: Bool = false, saving: Bool = true, actionRecorded: ((String) -> Void)? = nil) throws -> MarkVersion {
        try requireHistoryNow()

        guard let selected = markVersions(of: uid).first(where: { $0.uid == version }),
              let snapshot = MarkVersions.resolved(selected, in: fetch(MarkVersion.self)) else {
            throw Problem.message("That earlier highlight version is not here")
        }
        let existing = markRow(uid)
        // Older builds could delete the identity but retain its versions. Recovery must preserve
        // unknown meaning, and Undo must see that there was no live identity before this action.
        guard snapshot.meaningKnown || (restoringRemoved && existing == nil) else {
            throw Problem.message("This highlight’s meaning has not arrived. Bring Back waits for its earlier versions.")
        }
        let row = existing ?? snapshot.make()
        let before = MarkSnapshot(row), wasRemoved = existing == nil || row.removedAt != nil
        if row.modelContext == nil { context.insert(row) }
        snapshot.apply(to: row); row.updatedAt = .now
        let removed = restoringRemoved ? false : selected.removed
        row.removedAt = removed ? .now : nil
        var after = snapshot; after.updatedAt = row.updatedAt
        let action = record(before: wasRemoved ? [] : [before], after: removed ? [] : [after])
        recordVersion(row, before: before, removed: removed, restoring: true, meaningSourceUID: selected.uid, meaningKnown: snapshot.meaningKnown)
        log("highlight-brought-back", uid, selected.uid)
        if saving { do { try saveHistory() } catch { context.rollback(); throw error } }
        actionRecorded?(action)
        return MarkVersions.heads(markVersions(of: uid)).first!
    }
    /// Pure projection first: restore blockers, then selectively hide all extras the restores expose.
    func placeBringBackPlan(_ uid: String, moment: History.Moment, snapshot: History.Snapshot? = nil) -> (History.PlaceDiff, [WritingChange]) {
        let data = snapshot ?? historySnapshot()
        let place = data.places.first { $0.id == uid }
        let missing = DrawingFiles.missingPieces(in: context)
        // The convenience query excludes missing external files; completeness needs raw identities.
        let rows = acceptedLeafPieces(fetch(WritingPiece.self, #Predicate { $0.placeUID == uid }))
        let hasMissing = rows.contains { missing.contains($0.uid) }
        let unreadable = rows.contains { row in
            guard !missing.contains(row.uid), !WritingRule.leafMetadata(row) else { return false }
            guard WritingRule.drawable(row), let raw = (try? JSONSerialization.jsonObject(with: row.elements)) as? [[String: Any]] else { return true }
            return raw.count != row.elementList.count
        }
        var migrationReason: String?
        if let writing = pageWriting(uid) {
            let legacy = legacy(writing)
            let kind = Self.earlierWritingEvent
            let earlierCount = fetch(HistoryEvent.self, #Predicate { $0.kind == kind && $0.itemUID == uid }).count
            if legacy.earlier.count != earlierCount {
                migrationReason = "Earlier writing has not arrived or cannot be read. Bring Back waits for it."
            } else {
                let pieces = writingPieces(place: uid), changes = writingChanges(place: uid)
                let plan = WritingMigration.plan(legacy,
                    sourcedPieces: pieces.filter { $0.sourceRecordUID == uid }.map(WritingRule.piece),
                    sourcedChanges: changes.filter { $0.sourceRecordUID == uid }.map(WritingRule.change),
                    alsoShown: WritingRule.shown(pieces: pieces.filter { $0.sourceRecordUID != uid }.filter(WritingRule.drawable).map(WritingRule.piece), changes: changes.map(WritingRule.change)))
                if !plan.isEmpty { migrationReason = "This place's earlier writing has not finished moving into pieces. Bring Back waits for it." }
            }
        }
        if let leaf = leaf(uid), let note = leaf.noteUID.flatMap(note), !noteHandwritingMoved(note) {
            migrationReason = "This note's legacy history has not finished moving. Bring Back waits for it."
        }
        let removedReason = place?.removedAt == nil ? nil : "This place is removed. Restore the place itself before Bring Back can show its earlier writing."
        let readiness = removedReason ?? place?.unavailable ?? migrationReason ?? (unreadable ? "Some writing cannot be read by this build. Bring Back waits for a complete place." : nil) ?? (hasMissing ? "Writing has not arrived; Bring Back waits for it" : nil)
            ?? (place == nil ? "This place is not here" : nil)
        var diff = History.placeDiff(data, place: uid, moment: moment, readiness: readiness)
        guard diff.refusal == nil else { return (diff, []) }
        let all = writingChanges(place: uid)
        let restored = Set(all.filter { $0.action == "restore" }.compactMap(\.undoesUID))
        let ids = Set(diff.removed.map(\.id))
        var ancestry = ids
        var again = true
        while again {
            let prior = ancestry
            for p in data.pieces where p.place == uid {
                for (element, parents) in p.row.replaces where ancestry.contains(element) { ancestry.formUnion(parents) }
            }
            again = prior != ancestry
        }
        let restore = all.filter { removal in
            guard removal.isRemoval, !restored.contains(removal.uid) else { return false }
            if !ids.isDisjoint(with: removal.elementIDs) { return true }
            // Only an ordinary erasure travels down a replacement chain. Restoring an ancestor's
            // move or history-remove would resurrect writing that does not block the target.
            return removal.action == "remove" && removal.byPieceUID == nil && !ancestry.isDisjoint(with: removal.elementIDs)
        }.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        var projected = data
        for removal in restore {
            projected.changes.append(.init(row: .init(uid: "preview/" + removal.uid, remove: false, elementIDs: [], undoes: removal.uid, byPiece: nil),
                place: uid, at: .now))
        }
        let shown = Set(History.placeState(projected, place: uid, at: .distantFuture).map(\.id))
        let target = Set(diff.target.map(\.id))
        guard target.isSubset(of: shown) else {
            diff.refusal = "Some earlier writing has not arrived. Bring Back waits for a complete place."
            return (diff, [])
        }
        diff.selectiveRemovalIDs = shown.subtracting(target).sorted()
        projected.changes.append(.init(row: .init(uid: "preview/selective", remove: true,
            elementIDs: diff.selectiveRemovalIDs, undoes: nil, byPiece: nil, carries: false), place: uid, at: .now))
        guard Set(History.placeState(projected, place: uid, at: .distantFuture).map(\.id)) == target else {
            diff.refusal = "This moment cannot be read completely. Nothing changed."
            return (diff, [])
        }
        return (diff, restore)
    }
    /// Stage the entire group and its durable Undo receipt, then save once.
    @discardableResult
    func bringBackPlace(_ uid: String, moment: History.Moment, saving: Bool = true) throws -> String? {
        try requireHistoryNow()

        let (diff, removals) = placeBringBackPlan(uid, moment: moment)
        if let why = diff.refusal { throw Problem.message(why) }
        guard !removals.isEmpty || !diff.selectiveRemovalIDs.isEmpty else { return nil }
        let group = UUID().uuidString.lowercased()
        // Freeze what each erasure already affected, including known moved descendants.
        // Later arrivals (even backdated ones) must not enter an Undo's removal scope.
        let pieces = writingPieces(place: uid).filter(WritingRule.drawable).map(WritingRule.piece)
        do {
            var receipt: [[String: Any]] = []
            for removal in removals {
                let restore = WritingChange(placeUID: uid, action: "restore", undoes: removal.uid, device: device)
                context.insert(restore)
                var change: [String: Any] = ["restore": restore.uid, "removal": removal.uid, "ids": removal.elementIDs,
                    "byPiece": removal.byPieceUID ?? NSNull(), "action": removal.action,
                    "sourceRecord": removal.sourceRecordUID ?? NSNull()]
                if removal.action == "remove", removal.byPieceUID == nil {
                    change["hide"] = historyErasureScope(removal.elementIDs, pieces: pieces)
                }
                receipt.append(change)
            }
            let removal = try removeElements(diff.selectiveRemovalIDs, place: uid, onlyThese: true, saving: false)
            let bytes = try JSONSerialization.data(withJSONObject: ["place": uid, "changes": receipt,
                "removes": removal.map { [$0.uid] } ?? []], options: [.sortedKeys])
            guard bytes.count <= StudyRetainedContext.detailLimit else {
                throw Problem.message("This moment is too large to bring back in one action")
            }
            context.insert(HistoryEvent(kind: "history-bring-back", itemUID: group,
                detail: String(decoding: bytes, as: UTF8.self), device: device))
            if saving { try saveHistory() }
            return group
        } catch { context.rollback(); throw error }
    }
    func undoPlaceBringBack(_ group: String) throws {
        try requireHistoryNow()

        guard let event = fetch(HistoryEvent.self).first(where: { $0.kind == "history-bring-back" && $0.itemUID == group }),
              let row = try JSONSerialization.jsonObject(with: Data(event.detail.utf8)) as? [String: Any],
              let place = row["place"] as? String, let changes = row["changes"] as? [[String: Any]] else {
            throw Problem.message("That Bring Back receipt is not here")
        }
        guard !fetch(HistoryEvent.self).contains(where: { $0.kind == "history-undo" && $0.itemUID == group }) else { return }
        // Round 1 receipts have no `removes`. Validate the whole receipt before inserting any row.
        guard (row["removes"] == nil || row["removes"] is [String]), changes.allSatisfy({
            $0["ids"] is [String] && WritingRule.removals.contains($0["action"] as? String ?? "")
                && ($0["byPiece"] == nil || $0["byPiece"] is NSNull || $0["byPiece"] is String)
                && ($0["hide"] == nil || ($0["hide"] is [String] && Set($0["ids"] as! [String]).isSubset(of: Set($0["hide"] as! [String]))))
                && ($0["sourceRecord"] == nil || $0["sourceRecord"] is NSNull || $0["sourceRecord"] is String)
        }) else { throw Problem.message("That Bring Back receipt cannot be undone by this build") }
        guard !changes.contains(where: { $0["action"] as? String == "remove" && $0["byPiece"] as? String == nil && $0["hide"] == nil }) else {
            // Old receipts cannot tell an original descendant from one delivered later.
            // A carrying compensation would hide that later writing, even after this Undo.
            throw Problem.message("This earlier Bring Back did not keep its erasure scope. Undo cannot safely distinguish later writing. Use Earlier Versions… to choose the writing to bring back.")
        }
        // Old receipts predate sourceRecord. Recover it from their immutable removal before
        // staging anything: nil is a standing erase, so missing provenance must never be guessed.
        let recordedChanges = writingChanges(place: place)
        let compensations: [(change: [String: Any], sourceRecord: String?)] = try changes.map { change in
            if let source = change["sourceRecord"] { return (change, source as? String) }
            guard let uid = change["removal"] as? String,
                  let recorded = recordedChanges.first(where: { $0.uid == uid }) else {
                throw Problem.message("That Bring Back removal has not arrived. Undo waits for its source.")
            }
            return (change, recorded.sourceRecordUID)
        }
        do {
            for removal in row["removes"] as? [String] ?? [] {
                context.insert(WritingChange(placeUID: place, action: "restore", undoes: removal, device: device))
            }
            for (change, sourceRecord) in compensations {
                if change["action"] as? String == "remove", change["byPiece"] as? String == nil {
                    // Hide only the frozen erasure scope (never a later replacement), keeping
                    // the removal's legacy-drop provenance.
                    let hide = WritingChange(placeUID: place, action: "history-remove", elementIDs: change["hide"] as! [String],
                        sourceRecordUID: sourceRecord, device: device)
                    context.insert(hide)
                    log("writing-removed", hide.uid, "\(hide.elementIDs.count) at \(place)")
                } else {
                    // Keep both move ancestry and legacy-drop provenance. Neither may turn into a
                    // standing erase of a replacement or a Save-as-a-New-Note copy.
                    context.insert(WritingChange(placeUID: place, action: change["action"] as! String,
                        elementIDs: change["ids"] as! [String], byPiece: change["byPiece"] as? String,
                        sourceRecordUID: sourceRecord, device: device))
                }
            }
            log("history-undo", group)
            try saveHistory()
        } catch { context.rollback(); throw error }
    }

    private func historyErasureScope(_ ids: [String], pieces: [WritingRule.Piece]) -> [String] {
        var scope = Set(ids)
        var changed = true
        while changed {
            changed = false
            for piece in pieces {
                for (element, parents) in piece.replaces where !scope.contains(element) && !scope.isDisjoint(with: parents) {
                    scope.insert(element); changed = true
                }
            }
        }
        return scope.sorted()
    }
}
