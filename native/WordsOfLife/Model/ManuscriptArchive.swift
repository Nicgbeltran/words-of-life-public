import Foundation
import SwiftData

// Manuscripts in the archive (lane w1-writing): a section of their own, `manuscripts`, which the web
// app's restore passes over and `wol manuscripts` reads (server/writing.py). Import adds what's
// missing by uid and never replaces writing or a Trash state already here.

extension Manuscripts {
    static func footnoteRows(_ footnotes: [ManuscriptFootnote]) throws -> [Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(footnotes)) as? [Any] ?? []
    }

    @MainActor static func exportRows(_ context: ModelContext) throws -> [String: Any] {
        let manuscripts = resolved(try context.fetch(FetchDescriptor<Manuscript>())).archiveOrdered(at: \.createdAt, uid: \.uid)
        let revisions = History.unique(try context.fetch(FetchDescriptor<ManuscriptRevision>()), id: \.uid)
            .archiveOrdered(at: \.createdAt, uid: \.uid)
        return ["version": 1, "manuscripts": manuscripts.map { m -> [String: Any] in
            ["id": m.uid, "title": m.title, "prep_id": m.prepUID.isEmpty ? NSNull() : m.prepUID as Any,
             "tray": (try? JSONSerialization.jsonObject(with: Data(m.trayJSON.utf8))) ?? [],
             "created_at": StudyExport.iso(m.createdAt), "updated_at": StudyExport.iso(m.updatedAt), "deleted_at": StudyExport.iso(m.deletedAt),
             "state_version": m.effectiveStateVersion, "state_changed_at": StudyExport.iso(m.stateChangedAt), "state_change_id": m.stateChangeUID]
        }, "revisions": try revisions.map { r -> [String: Any] in
            ["id": r.uid, "manuscript_id": r.manuscriptUID, "parent_id": r.parentUID ?? NSNull(), "merges": r.mergedUIDs,
             "body": r.body, "footnotes": try footnoteRows(r.footnotes), "created_at": StudyExport.iso(r.createdAt), "device": r.device,
             "author": r.author, "model": r.modelName, "request": r.request]
        }]
    }

    /// Checks the whole section first, then inserts what's missing.
    @MainActor static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        if section.isEmpty { return 0 }
        guard section["version"] as? Int == 1, let rows = section["manuscripts"] as? [[String: Any]],
              let revisions = section["revisions"] as? [[String: Any]] else { throw StudyActions.Problem.message("The manuscripts section cannot be read") }
        func text(_ r: [String: Any], _ key: String) throws -> String {
            guard let v = r[key] as? String, !v.isEmpty else { throw StudyActions.Problem.message("A manuscript needs its \(key)") }; return v
        }
        let ids = Set(try rows.map { try text($0, "id") })
        var parsed: [(ManuscriptRevision, [ManuscriptFootnote])] = []
        for r in revisions {
            let uid = try text(r, "id"), owner = try text(r, "manuscript_id")
            guard ids.contains(owner), let body = r["body"] as? String, body.count <= maxCharacters else { throw StudyActions.Problem.message("A manuscript's version cannot be read") }
            let notes = try JSONDecoder().decode([ManuscriptFootnote].self, from: JSONSerialization.data(withJSONObject: r["footnotes"] ?? []))
            _ = try checked(body: body, footnotes: notes)
            let rev = ManuscriptRevision(uid: uid, manuscriptUID: owner, parentUID: r["parent_id"] as? String, body: body,
                                         footnotesJSON: encode(notes), createdAt: WebImport.date(r["created_at"]) ?? .now,
                                         merges: r["merges"] as? [String] ?? [], device: r["device"] as? String ?? "")
            rev.author = r["author"] as? String ?? ""; rev.modelName = r["model"] as? String ?? ""; rev.request = r["request"] as? String ?? ""
            parsed.append((rev, notes))
        }
        var haveM = Set(try context.fetch(FetchDescriptor<Manuscript>()).map(\.uid))
        var haveR = Set(try context.fetch(FetchDescriptor<ManuscriptRevision>()).map(\.uid))
        var count = 0
        for r in rows {
            let uid = try text(r, "id")
            guard !haveM.contains(uid) else { continue }
            let title = try Manuscripts.title(r["title"] as? String ?? "")
            let tray = try JSONDecoder().decode([ManuscriptTraySource].self, from: JSONSerialization.data(withJSONObject: r["tray"] ?? []))
            let m = Manuscript(uid: uid, title: title, createdAt: WebImport.date(r["created_at"]) ?? .now)
            m.prepUID = r["prep_id"] as? String ?? ""
            m.trayJSON = encode(tray.filter { ManuscriptTraySource.kinds.contains($0.kind) })
            m.updatedAt = WebImport.date(r["updated_at"]) ?? m.createdAt
            m.deletedAt = WebImport.date(r["deleted_at"])
            m.stateVersion = r["state_version"] as? Int ?? 0
            m.stateChangedAt = WebImport.date(r["state_changed_at"])
            m.stateChangeUID = r["state_change_id"] as? String ?? ""
            context.insert(m); haveM.insert(uid); count += 1
        }
        for (rev, _) in parsed where !haveR.contains(rev.uid) {
            context.insert(rev); haveR.insert(rev.uid); count += 1
        }
        return count
    }
}

extension Array {
    /// Archive order (lane w1-writing): by the time as the archive writes it (to the millisecond), then
    /// uid. Ordering by the stored time put two records made in one millisecond in a different order
    /// after a restore, so export, import, export didn't give the same file.
    func archiveOrdered(at: KeyPath<Element, Date>, uid: KeyPath<Element, String>) -> [Element] {
        map { (StudyExport.iso($0[keyPath: at]) as? String ?? "", $0[keyPath: uid], $0) }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}
